package uz.kamol.car_launcher

import android.content.Context
import android.content.SharedPreferences
import org.json.JSONArray
import org.json.JSONObject

/**
 * Aggregates live OBD values into engine-health readings (see health_rules.dart for the norms).
 *
 *  Warm idle  = coolant >= 80 °C, speed 0, 500..1300 rpm, held for [IDLE_SETTLE_MS].
 *               Over the last [WINDOW_MS] of warm idle: mean rpm, rpm standard deviation, MAP, STFT, LTFT.
 *  O2 sensor  = transitions across 0.45 V (hysteresis 0.30 / 0.60 V) in closed loop, per 10 s; min/max voltage.
 *  Warm-up    = minutes from a cold start (< 40 °C) to 80 °C.
 *  Charging   = mean voltage with rpm > 600.
 *  Resting    = engine stopped (rpm < 100), last [REST_WINDOW_MS]: median of the samples within
 *               [REST_BAND_V] of the window maximum. The starter dip (rpm still 0 while it cranks) is far
 *               below the maximum and drops out; frozen once the engine runs.
 *  Cranking   = lowest voltage in the [CRANK_WINDOW_MS] before rpm first exceeds 400 (ObdManager polls ATRV
 *               several times a second while the engine is stopped). Kept with the coolant temperature.
 *  Baseline   = "remember as normal": the next [BASELINE_SAMPLES] warm-idle minutes give mean and
 *               standard deviation per idle value; health_rules.dart flags drift beyond 2σ / 3σ.
 *
 * A day's warm-idle averages are stored in CarDb.health for trends (at most once a minute).
 * Called on the OBD worker thread; snapshot() from any thread.
 */
object HealthMonitor {

    private const val IDLE_SETTLE_MS = 20_000L
    private const val WINDOW_MS = 60_000L
    private const val MIN_WINDOW_MS = 30_000L
    private const val SAVE_EVERY_MS = 60_000L
    private const val CRANK_WINDOW_MS = 5_000L

    /** Starts kept for the battery trend; a park this long (hours) counts as "overnight". */
    private const val HISTORY_MAX = 40
    private const val MIN_PARK_H = 6.0
    private const val REST_WINDOW_MS = 30_000L
    private const val REST_BAND_V = 0.4
    const val BASELINE_SAMPLES = 10
    private val BASELINE_KEYS = listOf("rpm", "rpmSd", "map", "stft", "ltft", "load", "timing")

    private var prefs: SharedPreferences? = null

    // cranking
    private val stoppedVolts = ArrayDeque<Sample>()
    private var wasRunning = false
    private var crank: Map<String, Any?>? = null

    /** Last cranking dips and pre-start voltages after a long park, oldest first (see [remember]). */
    private var crankHistory = JSONArray()
    private var parkHistory = JSONArray()

    /** Last time the engine was seen running (saved once a minute): parking time at the next start. */
    private var lastRunningTs = 0L
    private var lastRunningSaved = 0L

    // baseline
    private var baseline: Map<String, DoubleArray>? = null // key -> [mean, sd]
    private var baselineTs = 0L
    private var baselineCollect: MutableList<Map<String, Double>>? = null
    private var lastBaselineSample = 0L

    @Synchronized
    fun init(context: Context) {
        if (prefs != null) return
        val p = context.applicationContext.getSharedPreferences("health", Context.MODE_PRIVATE)
        prefs = p
        try {
            crankHistory = JSONArray(p.getString("crank_history", "[]"))
            parkHistory = JSONArray(p.getString("park_history", "[]"))
            lastRunningTs = p.getLong("last_running_ts", 0L)
            p.getString("crank", null)?.let { json ->
                val o = JSONObject(json)
                crank = mapOf(
                    "v" to o.getDouble("v"),
                    "t" to if (o.has("t")) o.getDouble("t") else null,
                    "ts" to o.getLong("ts"),
                )
            }
            p.getString("baseline", null)?.let { json ->
                val o = JSONObject(json)
                baselineTs = o.optLong("ts")
                val keys = o.getJSONObject("values")
                baseline = keys.keys().asSequence().associateWith { k ->
                    val a = keys.getJSONArray(k)
                    doubleArrayOf(a.getDouble(0), a.getDouble(1))
                }
            }
        } catch (e: Exception) {
            android.util.Log.w("HealthMonitor", "prefs read failed", e)
        }
    }

    /** Starts collecting a new personal baseline (the old one stays until the new one is complete). */
    @Synchronized
    fun startBaseline() {
        baselineCollect = mutableListOf()
        lastBaselineSample = 0L
    }

    @Synchronized
    fun clearBaseline() {
        baselineCollect = null
        baseline = null
        baselineTs = 0L
        prefs?.edit()?.remove("baseline")?.apply()
    }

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
    private val resting = ArrayDeque<Sample>()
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

        // --- cranking dip: remember voltages while stopped, take the minimum on the start edge
        val volt = v["voltage"]
        if (!running) {
            if (volt != null && (stoppedVolts.isEmpty() || stoppedVolts.last().ts != now)) stoppedVolts.addLast(Sample(now, volt))
            prune(stoppedVolts, now - CRANK_WINDOW_MS)
        } else if (!wasRunning) {
            onEngineStarted(now, coolant)
        }
        wasRunning = running
        if (running) {
            lastRunningTs = now
            if (now - lastRunningSaved > 60_000L) {
                lastRunningSaved = now
                prefs?.edit()?.putLong("last_running_ts", now)?.apply()
            }
        }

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
                resting.addLast(Sample(now, volt))
                prune(resting, now - REST_WINDOW_MS)
                // A few samples first: an adapter that connects mid-cranking must not report the dip
                if (resting.size >= 3) restingVoltage = restingOf(resting)
            }
        }
        if (running) resting.clear()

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
        collectBaseline(now, agg)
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

    /**
     * The starter pulls 150-250 A, close to the 270 A load test of the repair manual, so the lowest voltage
     * during cranking shows the battery state. Valid only if a real dip was seen (>= 0.5 V below resting):
     * otherwise the adapter connected after the start.
     */
    private fun onEngineStarted(now: Long, coolant: Double?) {
        val samples = stoppedVolts.toList()
        stoppedVolts.clear()
        if (samples.size < 3) return
        val min = samples.minOf { it.v }
        val before = samples.first().v
        if (before - min < 0.5) return
        val result = mapOf("v" to min, "t" to coolant, "ts" to now)
        crank = result
        val o = JSONObject().put("v", min).put("ts", now)
        if (coolant != null) o.put("t", coolant)
        crankHistory = remember(crankHistory, JSONObject(o.toString()))
        val e = prefs?.edit()?.putString("crank", o.toString())?.putString("crank_history", crankHistory.toString())

        // Voltage just before the start after a long park = how well the battery held overnight
        // (surface charge is gone after ~6 h; ACC load sags it ~0.1 V).
        val parkedH = if (lastRunningTs == 0L) null else (now - lastRunningTs) / 3_600_000.0
        if (parkedH != null && parkedH >= MIN_PARK_H) {
            parkHistory = remember(parkHistory, JSONObject().put("v", before).put("h", parkedH).put("ts", now))
            e?.putString("park_history", parkHistory.toString())
        }
        e?.apply()
    }

    /** Appends [o], keeps the last [HISTORY_MAX]. */
    private fun remember(list: JSONArray, o: JSONObject): JSONArray {
        list.put(o)
        if (list.length() <= HISTORY_MAX) return list
        return JSONArray().also { out -> for (i in list.length() - HISTORY_MAX until list.length()) out.put(list.get(i)) }
    }

    private fun toList(a: JSONArray): List<Map<String, Any?>> = (0 until a.length()).map { i ->
        val o = a.getJSONObject(i)
        o.keys().asSequence().associateWith { k -> o.get(k) }
    }

    /** One sample per warm-idle minute; after [BASELINE_SAMPLES] the baseline is stored. */
    private fun collectBaseline(now: Long, agg: Map<String, Double>) {
        val list = baselineCollect ?: return
        if (now - lastBaselineSample < WINDOW_MS) return
        lastBaselineSample = now
        list.add(HashMap(agg))
        if (list.size < BASELINE_SAMPLES) return

        val result = HashMap<String, DoubleArray>()
        for (key in BASELINE_KEYS) {
            val xs = list.mapNotNull { it[key] }
            if (xs.size < BASELINE_SAMPLES / 2) continue
            val mean = xs.average()
            val sd = Math.sqrt(xs.sumOf { (it - mean) * (it - mean) } / xs.size)
            result[key] = doubleArrayOf(mean, sd)
        }
        baseline = result
        baselineTs = now
        baselineCollect = null
        val values = JSONObject()
        for ((k, a) in result) values.put(k, org.json.JSONArray().put(a[0]).put(a[1]))
        prefs?.edit()?.putString("baseline", JSONObject().put("ts", now).put("values", values).toString())?.apply()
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

    /** Median of the samples within [REST_BAND_V] of the maximum (cranking dip excluded). */
    private fun restingOf(q: ArrayDeque<Sample>): Double? {
        if (q.isEmpty()) return null
        val top = q.maxOf { it.v }
        val xs = q.map { it.v }.filter { it >= top - REST_BAND_V }.sorted()
        return if (xs.size % 2 == 1) xs[xs.size / 2] else (xs[xs.size / 2 - 1] + xs[xs.size / 2]) / 2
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
            "crank" to crank?.let { HashMap(it) },
            "crankHistory" to toList(crankHistory),
            "parkHistory" to toList(parkHistory),
            "baseline" to baseline?.mapValues { listOf(it.value[0], it.value[1]) },
            "baselineTs" to if (baselineTs == 0L) null else baselineTs,
            "baselineProgress" to baselineCollect?.size,
        )
    }

    fun history(days: Int): List<Map<String, Any?>> {
        val from = TripRecorder.day(System.currentTimeMillis() - days * 86_400_000L)
        return TripRecorder.database()?.health(from) ?: emptyList()
    }
}
