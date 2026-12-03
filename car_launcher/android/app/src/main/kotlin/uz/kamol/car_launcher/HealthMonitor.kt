package uz.kamol.car_launcher

/**
 * Aggregates live OBD values into engine-health readings (see health_rules.dart for the norms).
 *
 *  Warm idle  = coolant >= 80 °C, speed 0, 500..1300 rpm, held for [IDLE_SETTLE_MS].
 *               Over the last [WINDOW_MS] of warm idle: mean rpm, rpm standard deviation, MAP, STFT, LTFT.
 *  O2 sensor  = transitions across 0.45 V (hysteresis 0.30 / 0.60 V) in closed loop, per 10 s; min/max voltage.
 *  Warm-up    = minutes from a cold start (< 40 °C) to 80 °C.
 *  Charging   = mean voltage with rpm > 600; resting = last voltage with the engine stopped.
 *
 * A day's warm-idle averages are stored in CarDb.health for trends (at most once a minute).
 * Called on the OBD worker thread; snapshot() from any thread.
 */
object HealthMonitor {

    private const val IDLE_SETTLE_MS = 20_000L
    private const val WINDOW_MS = 60_000L
    private const val MIN_WINDOW_MS = 30_000L
    private const val SAVE_EVERY_MS = 60_000L

    private class Sample(val ts: Long, val v: Double)

    private val idle = HashMap<String, ArrayDeque<Sample>>()
    private var idleSince = 0L
    private var lastIdle: Map<String, Double>? = null
    private var lastIdleTs = 0L
    private var lastSave = 0L

    // O2
    private var o2Rich: Boolean? = null
    private val o2Switches = ArrayDeque<Long>()
    private val o2Values = ArrayDeque<Sample>()
    private var closedLoopSince = 0L

    // session
    private var sessionStart = 0L
    private var runningSince = 0L
    private var coolantStart: Double? = null
    private var warmupMin: Double? = null
    private var maxCoolant: Double? = null
    private val charging = ArrayDeque<Sample>()
    private var restingVoltage: Double? = null

    @Synchronized
    fun onSessionStart() {
        sessionStart = System.currentTimeMillis()
        runningSince = 0L
        coolantStart = null
        warmupMin = null
        maxCoolant = null
        charging.clear()
        idle.clear()
        idleSince = 0L
        resetO2()
    }

    private fun resetO2() {
        o2Rich = null
        o2Switches.clear()
        o2Values.clear()
        closedLoopSince = 0L
    }

    @Synchronized
    fun onSample(v: Map<String, Double>) {
        val now = System.currentTimeMillis()
        val rpm = v["rpm"]
        val coolant = v["coolant"]
        val speed = v["speed"]
        val running = rpm != null && rpm > 400

        // --- session: warm-up, max coolant, voltages
        if (running && runningSince == 0L) runningSince = now
        if (coolant != null) {
            if (coolantStart == null) coolantStart = coolant
            maxCoolant = maxOf(maxCoolant ?: coolant, coolant)
            val start = coolantStart!!
            if (warmupMin == null && start < 40 && coolant >= 80 && runningSince > 0) {
                warmupMin = (now - runningSince) / 60_000.0
                save(now, mapOf("warmup" to warmupMin))
            }
        }
        v["voltage"]?.let { volt ->
            if (rpm != null && rpm > 600) {
                charging.addLast(Sample(now, volt))
                prune(charging, now - 30_000)
            } else if (rpm != null && rpm < 100) {
                restingVoltage = volt
            }
        }

        // --- O2 switching, closed loop only (PID 03 = 2)
        val closedLoop = v["fuelSys"]?.toInt() == 2 && running
        val o2 = v["o2"]
        if (!closedLoop || o2 == null) {
            if (closedLoopSince != 0L) resetO2()
        } else {
            if (closedLoopSince == 0L) closedLoopSince = now
            val rich = when {
                o2 > 0.60 -> true
                o2 < 0.30 -> false
                else -> o2Rich
            }
            if (rich != null && o2Rich != null && rich != o2Rich) o2Switches.addLast(now)
            if (rich != null) o2Rich = rich
            o2Values.addLast(Sample(now, o2))
            while (o2Switches.isNotEmpty() && o2Switches.first() < now - WINDOW_MS) o2Switches.removeFirst()
            prune(o2Values, now - WINDOW_MS)
        }

        // --- warm idle
        val isIdle = running && rpm!! < 1300 && coolant != null && coolant >= 80 && speed != null && speed < 1
        if (!isIdle) {
            if (idleSince != 0L) {
                idleSince = 0L
                idle.clear()
            }
            return
        }
        if (idleSince == 0L) idleSince = now
        if (now - idleSince < IDLE_SETTLE_MS) return
        for (key in listOf("rpm", "map", "stft", "ltft", "load", "timing")) {
            val x = v[key] ?: continue
            val q = idle.getOrPut(key) { ArrayDeque() }
            q.addLast(Sample(now, x))
            prune(q, now - WINDOW_MS)
        }
        val rpmQ = idle["rpm"] ?: return
        if (rpmQ.size < 10 || now - rpmQ.first().ts < MIN_WINDOW_MS) return

        val agg = HashMap<String, Double>()
        for ((key, q) in idle) if (q.isNotEmpty()) agg[key] = q.sumOf { it.v } / q.size
        val mean = agg["rpm"]!!
        agg["rpmSd"] = Math.sqrt(rpmQ.sumOf { (it.v - mean) * (it.v - mean) } / rpmQ.size)
        lastIdle = agg
        lastIdleTs = now
        if (now - lastSave >= SAVE_EVERY_MS) {
            save(
                now,
                mapOf(
                    "ltft" to agg["ltft"],
                    "stft" to agg["stft"],
                    "idle_rpm" to agg["rpm"],
                    "idle_sd" to agg["rpmSd"],
                    "map" to agg["map"],
                    "volt" to chargingVoltage(),
                ),
            )
        }
    }

    private fun save(now: Long, values: Map<String, Double?>) {
        lastSave = now
        try {
            TripRecorder.database()?.upsertHealth(TripRecorder.day(now), values)
        } catch (e: Exception) {
            android.util.Log.w("HealthMonitor", "save failed", e)
        }
    }

    private fun prune(q: ArrayDeque<Sample>, before: Long) {
        while (q.isNotEmpty() && q.first().ts < before) q.removeFirst()
    }

    private fun chargingVoltage(): Double? = if (charging.size < 3) null else charging.sumOf { it.v } / charging.size

    @Synchronized
    fun snapshot(): Map<String, Any?> {
        val now = System.currentTimeMillis()
        val o2Window = if (closedLoopSince == 0L) 0L else now - closedLoopSince
        return mapOf(
            "idle" to lastIdle?.let { HashMap(it) },
            "idleAgeSec" to if (lastIdleTs == 0L) null else (now - lastIdleTs) / 1000.0,
            "o2PerTen" to if (o2Window >= MIN_WINDOW_MS) o2Switches.size * 10_000.0 / minOf(o2Window, WINDOW_MS) else null,
            "o2Min" to o2Values.minOfOrNull { it.v },
            "o2Max" to o2Values.maxOfOrNull { it.v },
            "warmupMin" to warmupMin,
            "coolantStart" to coolantStart,
            "runMin" to if (runningSince == 0L) null else (now - runningSince) / 60_000.0,
            "maxCoolant" to maxCoolant,
            "chargingV" to chargingVoltage(),
            "restingV" to restingVoltage,
        )
    }

    fun history(days: Int): List<Map<String, Any?>> {
        val from = TripRecorder.day(System.currentTimeMillis() - days * 86_400_000L)
        return TripRecorder.database()?.health(from) ?: emptyList()
    }
}
