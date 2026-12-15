package uz.kamol.car_launcher

import android.content.ContentValues
import android.content.Context
import android.content.SharedPreferences
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.max

/**
 * Logbook: odometer, daily km, trips, refuels, service reminders, 0-100 runs.
 * Fed by ObdManager after every poll cycle (worker thread); all methods are synchronized.
 *
 * Distance: trapezoid integration of OBD speed, km += (v1 + v2) / 2 · Δt(h) · tireFactor.
 * Fuel:     liters += fuelRate(L/h) · Δt(h).
 * Gaps (km driven while the app was not connected) are filled from PID 31 (km since DTC clear).
 */
object TripRecorder {

    private const val PREFS = "logbook"

    /** Larger gaps between speed samples are not integrated (lost connection). */
    private const val MAX_SAMPLE_GAP_MS = 5_000L
    private const val FLUSH_INTERVAL_MS = 30_000L

    /** Trips shorter than this are not stored. */
    private const val MIN_TRIP_KM = 0.1

    /** App restarted with the ignition on within this time after the last save -> continue that trip. */
    private const val RESUME_WINDOW_MS = 10 * 60_000L

    /**
     * Ignition off shorter than this (minutes, setting "tripMergeMin") is a stop inside the same trip:
     * shop, fuel station, mosque. Longer -> the trip ended at the moment the power went off.
     */
    private const val DEFAULT_MERGE_MIN = 30
    private const val SPEED_SAMPLE_MS = 10_000L
    private const val MAX_SPEED_SAMPLES = 4_320 // 12 h
    private const val HIGH_RPM = 3500.0
    private const val MOVING_KMH = 2.0

    // Tire circumference: ECU speed is calibrated for the stock tire (155/80 R13).
    //   R13 155/80: d = 13·25.4 + 2·155·0.80 = 578.2 mm
    //   R14 155/70: d = 14·25.4 + 2·155·0.70 = 572.6 mm
    private const val TIRE_R13_MM = 578.2
    private const val TIRE_R14_MM = 572.6

    /** Default service items (owner's manual, "severe conditions" for oil). */
    private class ServiceItem(val key: String, val name: String, val km: Int, val months: Int)

    private val SERVICE = listOf(
        ServiceItem("oil", "Масло и масляный фильтр", 7_500, 6),
        ServiceItem("cabin_filter", "Салонный фильтр", 15_000, 12),
        ServiceItem("air_filter", "Воздушный фильтр", 30_000, 24),
        ServiceItem("spark_plugs", "Свечи зажигания", 30_000, 24),
        ServiceItem("brake_fluid", "Тормозная жидкость", 45_000, 24),
        ServiceItem("belt", "Ремень генератора", 90_000, 72),
        ServiceItem("coolant", "Охлаждающая жидкость", 150_000, 60),
        ServiceItem("gear_oil", "Масло МКПП (75W-85)", 105_000, 84),
    )

    private lateinit var db: CarDb
    private lateinit var prefs: SharedPreferences
    private var initialized = false

    // persisted counters (cached)
    private var odometer = 0.0
    private var totalFuel = 0.0
    private var lastPid31: Double? = null

    // pending daily increments
    private var pendKm = 0.0
    private var pendLiters = 0.0
    private var pendSeconds = 0.0
    private var lastFlush = 0L

    // integration state
    private var lastSpeedTs = 0L
    private var lastSpeed = 0.0
    private var pid31SeenThisSession = false

    // current trip; the DB row is created once it reaches MIN_TRIP_KM (no empty trips)
    private var tripActive = false
    private var tripId = -1L
    private var tripStart = 0L
    private var tripKm = 0.0
    private var tripLiters = 0.0
    private var tripSeconds = 0.0
    private var tripMaxSpeed = 0.0
    private var tripOdoStart = 0.0
    private var tripMoving = 0.0
    private var tripIdle = 0.0
    private var tripHighRpm = 0.0
    private var tripMaxRpm = 0.0
    private var tripMaxCoolant: Double? = null
    private var tripAccelBase = 0 // EcoMonitor totals at trip start
    private var tripBrakeBase = 0
    private var tripAccelPrev = 0 // counts carried over from a resumed trip
    private var tripBrakePrev = 0
    private val tripSpeeds = ArrayList<Int>()
    private var lastSpeedSampleTs = 0L
    private var tripStops = 0
    private var tripParked = 0.0 // seconds with the ignition off inside the trip

    // acceleration
    private enum class Accel { IDLE, ARMED, RUNNING }

    private var accel = Accel.IDLE
    private var accelZeroTs = 0L
    private var accelStartTs = 0L
    private var accel60: Double? = null
    private var lastAccel100: Double? = null

    fun init(context: Context) {
        synchronized(this) {
            if (initialized) return
            db = CarDb(context.applicationContext)
            prefs = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            odometer = prefs.getString("odometer", null)?.toDoubleOrNull() ?: 0.0
            totalFuel = prefs.getString("total_fuel", null)?.toDoubleOrNull() ?: 0.0
            lastPid31 = prefs.getString("last_pid31", null)?.toDoubleOrNull()
            lastAccel100 = db.accel(100, 1).firstOrNull()?.get("seconds") as Double?
            migrateVeForTrims()
            // Old versions created a row at ignition ON: drop empty leftovers (keep a trip that may be resumed)
            db.deleteShortTrips(MIN_TRIP_KM, prefs.getLong("open_trip", -1L))
            initialized = true
        }
        // Outside our lock: CarState calls listeners under its own lock (avoids lock-order inversion)
        CarState.addListener { on -> if (on) startTrip() else endTrip() }
        if (CarState.ignitionOn) startTrip()
    }

    // DB caches for the live snapshot (pushed several times per second)
    private var fuelCache: List<CarDb.Fuel>? = null
    private var todayCacheDay = ""
    private var todayCacheKm = 0.0

    private fun fuelEntries(): List<CarDb.Fuel> = fuelCache ?: db.fuelAll().also { fuelCache = it }

    private fun todayFlushedKm(now: Long): Double {
        val d = day(now)
        if (d != todayCacheDay) {
            todayCacheDay = d
            todayCacheKm = db.dailyKm(d)
        }
        return todayCacheKm
    }

    // ---------------------------------------------------------------- settings

    val ve: Double
        @Synchronized get() = if (initialized) prefs.getFloat("ve", 0.80f).toDouble() else 0.80

    private val tireFactor: Double
        get() = if (prefs.getInt("tire", 13) == 14) TIRE_R14_MM / TIRE_R13_MM else 1.0

    @Synchronized
    fun settings(): Map<String, Any?> = mapOf(
        "ve" to ve,
        "tire" to prefs.getInt("tire", 13),
        "limitCity" to prefs.getInt("limit_city", 70),
        "limitHighway" to prefs.getInt("limit_highway", 100),
        "limitMode" to prefs.getString("limit_mode", "city"),
        "tolerance" to prefs.getInt("tolerance", 5),
        "fuelPrice" to prefs.getFloat("fuel_price", 0f).toDouble(),
        "ecoView" to prefs.getString("eco_view", "l100"),
        "homeTheme" to prefs.getString("home_theme", "classic"),
        "veAuto" to prefs.getBoolean("ve_auto", true),
        "veLastRatio" to prefs.getFloat("ve_last_ratio", 0f).toDouble().takeIf { it > 0 },
        "veAutoTs" to prefs.getLong("ve_auto_ts", 0L).takeIf { it > 0 },
        "tripMergeMin" to mergeMinutes,
        "prayerShow" to prefs.getBoolean("prayer_show", true),
        "mosqueShow" to prefs.getBoolean("mosque_show", true),
        "fuelShow" to prefs.getBoolean("fuel_show", true),
        "fuelLowPct" to prefs.getInt("fuel_low_pct", 20),
        "tgToken" to prefs.getString("tg_token", null),
        "tgName" to prefs.getString("tg_name", null),
        "tgQueue" to prefs.getString("tg_queue", null),
        "tgMonthly" to prefs.getString("tg_monthly", null),
    ) + BatteryGuard.settings()

    private val mergeMinutes: Int
        get() = prefs.getInt("trip_merge_min", DEFAULT_MERGE_MIN)

    @Synchronized
    fun setSetting(key: String, value: Any?) {
        if (key.startsWith("bat")) {
            BatteryGuard.setSetting(key, value)
            return
        }
        val e = prefs.edit()
        when (key) {
            "ve" -> e.putFloat("ve", (value as Number).toFloat().coerceIn(0.4f, 1.2f))
            "tire" -> e.putInt("tire", (value as Number).toInt())
            "limitCity" -> e.putInt("limit_city", (value as Number).toInt())
            "limitHighway" -> e.putInt("limit_highway", (value as Number).toInt())
            "limitMode" -> e.putString("limit_mode", value as String)
            "tolerance" -> e.putInt("tolerance", (value as Number).toInt())
            "fuelPrice" -> e.putFloat("fuel_price", (value as Number).toFloat().coerceAtLeast(0f))
            "ecoView" -> e.putString("eco_view", value as String)
            "homeTheme" -> e.putString("home_theme", value as String)
            "veAuto" -> e.putBoolean("ve_auto", value as Boolean)
            "tripMergeMin" -> e.putInt("trip_merge_min", (value as Number).toInt().coerceIn(1, 24 * 60))
            "prayerShow" -> e.putBoolean("prayer_show", value as Boolean)
            "mosqueShow" -> e.putBoolean("mosque_show", value as Boolean)
            "fuelShow" -> e.putBoolean("fuel_show", value as Boolean)
            "fuelLowPct" -> e.putInt("fuel_low_pct", (value as Number).toInt().coerceIn(5, 50))
            // Telegram bridge: device token from the Worker and the linked chat name; null removes.
            "tgToken" -> if (value == null) e.remove("tg_token") else e.putString("tg_token", value as String)
            "tgName" -> if (value == null) e.remove("tg_name") else e.putString("tg_name", value as String)
            "tgQueue" -> if (value == null) e.remove("tg_queue") else e.putString("tg_queue", value as String)
            "tgMonthly" -> e.putString("tg_monthly", value as String)
        }
        e.apply()
    }

    // ---------------------------------------------------------------- samples

    /** New OBD session: next PID 31 reading is compared with the stored one to fill the gap. */
    @Synchronized
    fun onObdConnected() {
        pid31SeenThisSession = false
        lastSpeedTs = 0L
    }

    /**
     * @param values  current OBD values (speed, rpm, fuelRate, distClear...)
     * @param speedTs time when "speed" was read in this cycle, null if not read
     */
    @Synchronized
    fun onSample(values: Map<String, Double>, speedTs: Long?) {
        if (!initialized) return
        val now = System.currentTimeMillis()

        values["distClear"]?.let { handlePid31(it) }

        val speed = values["speed"]
        if (speed != null && speedTs != null) {
            val dt = speedTs - lastSpeedTs
            if (lastSpeedTs > 0 && dt in 1..MAX_SAMPLE_GAP_MS) {
                val hours = dt / 3_600_000.0
                val km = (speed + lastSpeed) / 2 * hours * tireFactor
                val liters = (values["fuelRate"] ?: 0.0) * hours
                val rpm = values["rpm"] ?: 0.0
                val running = rpm > 300
                addDistance(km, liters, if (running) dt / 1000.0 else 0.0, toTrip = true)
                if (tripActive) {
                    val sec = dt / 1000.0
                    if (speed >= MOVING_KMH) tripMoving += sec else if (running) tripIdle += sec
                    if (rpm > HIGH_RPM) tripHighRpm += sec
                }
                updateAccel(speedTs, speed, lastSpeedTs, lastSpeed)
            } else {
                updateAccel(speedTs, speed, 0L, speed)
            }
            if (tripActive) {
                tripMaxSpeed = max(tripMaxSpeed, speed * tireFactor)
                if (speedTs - lastSpeedSampleTs >= SPEED_SAMPLE_MS && tripSpeeds.size < MAX_SPEED_SAMPLES) {
                    tripSpeeds.add((speed * tireFactor).toInt())
                    lastSpeedSampleTs = speedTs
                }
            }
            lastSpeedTs = speedTs
            lastSpeed = speed
        }

        if (tripActive) {
            values["rpm"]?.let { tripMaxRpm = max(tripMaxRpm, it) }
            values["coolant"]?.let { tripMaxCoolant = max(tripMaxCoolant ?: it, it) }
        }

        if (now - lastFlush > FLUSH_INTERVAL_MS) flush(now)
    }

    private fun handlePid31(km: Double) {
        val last = lastPid31
        if (!pid31SeenThisSession) {
            pid31SeenThisSession = true
            val gap = if (last != null) km - last else 0.0
            // Plausible gap only: DTC clear resets PID 31 (negative), huge values = garbage
            if (gap in 0.5..2_000.0) addDistance(gap, 0.0, 0.0, toTrip = false)
        }
        if (last == null || km != last) {
            lastPid31 = km
            prefs.edit().putString("last_pid31", km.toString()).apply()
        }
    }

    private fun addDistance(km: Double, liters: Double, seconds: Double, toTrip: Boolean) {
        odometer += km
        totalFuel += liters
        pendKm += km
        pendLiters += liters
        pendSeconds += seconds
        if (toTrip && tripActive) {
            tripKm += km
            tripLiters += liters
            tripSeconds += seconds
        }
    }

    private fun flush(now: Long) {
        lastFlush = now
        if (pendKm > 0 || pendLiters > 0 || pendSeconds > 0) {
            db.addDaily(day(now), pendKm, pendLiters, pendSeconds)
            todayCacheDay = "" // re-read on next snapshot
            pendKm = 0.0
            pendLiters = 0.0
            pendSeconds = 0.0
        }
        prefs.edit()
            .putString("odometer", odometer.toString())
            .putString("total_fuel", totalFuel.toString())
            .apply()
        if (tripActive) saveTrip(now)
    }

    // ---------------------------------------------------------------- trips

    @Synchronized
    private fun startTrip() {
        if (!initialized || tripActive) return
        val now = System.currentTimeMillis()
        tripActive = true
        tripId = -1L
        tripStart = now
        tripKm = 0.0
        tripLiters = 0.0
        tripSeconds = 0.0
        tripMaxSpeed = 0.0
        tripOdoStart = odometer
        tripMoving = 0.0
        tripIdle = 0.0
        tripHighRpm = 0.0
        tripMaxRpm = 0.0
        tripMaxCoolant = null
        tripAccelBase = EcoMonitor.totalAccel
        tripBrakeBase = EcoMonitor.totalBrake
        tripAccelPrev = 0
        tripBrakePrev = 0
        tripSpeeds.clear()
        lastSpeedSampleTs = 0L
        tripStops = 0
        tripParked = 0.0

        // Continue the open trip: a short stop with the ignition off (paused), or the app was restarted
        // while driving (process killed with the ignition on). "end" = last save = when the power went off.
        val open = prefs.getLong("open_trip", -1L)
        val paused = prefs.getBoolean("open_trip_paused", false)
        prefs.edit().remove("open_trip_paused").apply()
        if (open < 0) return
        val t = db.trip(open)
        val window = if (paused) mergeMinutes * 60_000L else max(mergeMinutes * 60_000L, RESUME_WINDOW_MS)
        val gap = if (t == null) Long.MAX_VALUE else now - (t["end"] as Long)
        if (t == null || gap > window) {
            prefs.edit().remove("open_trip").apply()
            return
        }
        fun d(k: String) = t[k] as Double?
        tripStops = (d("stops")?.toInt() ?: 0) + if (paused) 1 else 0
        tripParked = (d("parked_s") ?: 0.0) + if (paused) gap / 1000.0 else 0.0
        tripId = open
        tripStart = t["start"] as Long
        tripKm = d("km") ?: 0.0
        tripLiters = d("liters") ?: 0.0
        tripSeconds = d("seconds") ?: 0.0
        tripMaxSpeed = d("maxSpeed") ?: 0.0
        tripOdoStart = d("odo_start") ?: (odometer - tripKm)
        tripMoving = d("moving_s") ?: 0.0
        tripIdle = d("idle_s") ?: 0.0
        tripHighRpm = d("high_rpm_s") ?: 0.0
        tripMaxRpm = d("max_rpm") ?: 0.0
        tripMaxCoolant = d("max_coolant")
        tripAccelPrev = d("harsh_accel")?.toInt() ?: 0
        tripBrakePrev = d("harsh_brake")?.toInt() ?: 0
        (t["speeds"] as String?)?.split(',')?.mapNotNullTo(tripSpeeds) { it.toIntOrNull() }
    }

    /**
     * Ignition off: the trip is paused, not closed. Its row keeps end = now; the next ignition on
     * within [mergeMinutes] continues it (startTrip), a later one starts a new trip, so this one
     * stays ended at the moment the power went off.
     */
    @Synchronized
    private fun endTrip() {
        // A repeated "off" (already paused) must not drop the open trip
        if (!initialized || !tripActive) return
        flush(System.currentTimeMillis())
        val e = prefs.edit()
        if (tripId >= 0) e.putBoolean("open_trip_paused", true) else e.remove("open_trip")
        e.apply()
        tripActive = false
        tripId = -1L
        lastSpeedTs = 0L
        accel = Accel.IDLE
    }

    /** Insert the trip row once it reaches MIN_TRIP_KM, then keep it updated. */
    private fun saveTrip(now: Long) {
        if (tripId < 0 && tripKm < MIN_TRIP_KM) return
        val harshAccel = tripAccelPrev + (EcoMonitor.totalAccel - tripAccelBase)
        val harshBrake = tripBrakePrev + (EcoMonitor.totalBrake - tripBrakeBase)
        val v = ContentValues().apply {
            put("start", tripStart)
            put("end", now)
            put("km", tripKm)
            put("liters", tripLiters)
            put("max_speed", tripMaxSpeed)
            put("seconds", tripSeconds)
            put("odo_start", tripOdoStart)
            put("odo_end", odometer)
            put("moving_s", tripMoving)
            put("idle_s", tripIdle)
            put("harsh_accel", harshAccel)
            put("harsh_brake", harshBrake)
            put("high_rpm_s", tripHighRpm)
            put("max_rpm", tripMaxRpm.takeIf { it > 0 })
            put("max_coolant", tripMaxCoolant)
            put("score", EcoMonitor.tripScore(tripKm, tripMoving + tripIdle, tripLiters, harshAccel, harshBrake, tripHighRpm))
            put("speeds", tripSpeeds.joinToString(","))
            put("stops", tripStops)
            put("parked_s", tripParked)
        }
        if (tripId < 0) {
            tripId = db.insertTrip(v)
            prefs.edit().putLong("open_trip", tripId).apply()
        } else {
            db.updateTrip(tripId, v)
        }
    }

    // ---------------------------------------------------------------- 0-100

    /**
     * ARMED at standstill; RUNNING once speed > 0 (start = midpoint between last 0 and first > 0 sample).
     * Crossing times are linearly interpolated: t = t1 + (target - v1) · (t2 - t1) / (v2 - v1).
     * Cancel on deceleration or > 30 s.
     */
    private fun updateAccel(ts: Long, v: Double, prevTs: Long, prevV: Double) {
        when (accel) {
            Accel.IDLE, Accel.ARMED -> {
                if (v < 0.5) {
                    accel = Accel.ARMED
                    accelZeroTs = ts
                } else if (accel == Accel.ARMED && prevTs > 0) {
                    accel = Accel.RUNNING
                    accelStartTs = (accelZeroTs + ts) / 2
                    accel60 = null
                } else {
                    accel = Accel.IDLE
                }
            }
            Accel.RUNNING -> {
                val elapsed = (ts - accelStartTs) / 1000.0
                if (prevTs <= 0 || v < prevV - 3 || elapsed > 30) {
                    accel = if (v < 0.5) Accel.ARMED else Accel.IDLE
                    if (v < 0.5) accelZeroTs = ts
                    return
                }
                fun cross(target: Double): Double {
                    val t = prevTs + (target - prevV) * (ts - prevTs) / (v - prevV)
                    return (t - accelStartTs) / 1000.0
                }
                if (accel60 == null && v >= 60 && prevV < 60) {
                    val t60 = cross(60.0)
                    accel60 = t60
                    if (t60 > 1.5) db.addAccel(ts, 60, t60)
                }
                if (v >= 100 && prevV < 100) {
                    val t100 = cross(100.0)
                    if (t100 > 3) {
                        db.addAccel(ts, 100, t100)
                        lastAccel100 = t100
                    }
                    accel = Accel.IDLE
                }
            }
        }
    }

    // ---------------------------------------------------------------- live snapshot

    /** Small map pushed with every OBD update. */
    @Synchronized
    fun liveSnapshot(): Map<String, Any?> {
        if (!initialized) return emptyMap()
        val now = System.currentTimeMillis()
        val fuel = fuelState()
        return mapOf(
            "odometer" to odometer,
            "odometerSet" to prefs.contains("odometer_set"),
            "todayKm" to todayFlushedKm(now) + pendKm,
            "tripKm" to if (tripActive) tripKm else null,
            "tripLiters" to if (tripActive) tripLiters else null,
            "tripSeconds" to if (tripActive) tripSeconds else null,
            "sinceRefuelKm" to fuel.sinceKm,
            "sinceRefuelLiters" to fuel.sinceLiters,
            "fuelLeft" to fuel.left,
            "range" to fuel.range,
            "accelState" to accel.name.lowercase(),
            "accelElapsed" to if (accel == Accel.RUNNING) (now - accelStartTs) / 1000.0 else null,
            "accelLast" to lastAccel100,
            "oilKmLeft" to serviceKmLeft("oil"),
        )
    }

    // ---------------------------------------------------------------- odometer

    @Synchronized
    fun setOdometer(km: Double) {
        odometer = km
        prefs.edit().putString("odometer", km.toString()).putBoolean("odometer_set", true).apply()
    }

    // ---------------------------------------------------------------- fuel

    private class FuelState(val sinceKm: Double?, val sinceLiters: Double?, val left: Double?, val range: Double?)

    /**
     * since refuel: km / computed liters after the latest entry.
     * left = tank − computed liters since the last FULL refuel + partial refuels after it.
     * range = left / (computed L per km since that full refuel), once > 20 km driven.
     */
    private fun fuelState(): FuelState {
        val all = fuelEntries()
        val last = all.lastOrNull() ?: return FuelState(null, null, null, null)
        val sinceKm = odometer - last.odo
        val sinceLiters = totalFuel - last.calcTotal

        val fullIndex = all.indexOfLast { it.full }
        if (fullIndex < 0) return FuelState(sinceKm, sinceLiters, null, null)
        val full = all[fullIndex]
        val partials = all.drop(fullIndex + 1).sumOf { it.liters }
        val used = totalFuel - full.calcTotal
        val left = (CarSpec.FUEL_TANK_L - used + partials).coerceIn(0.0, CarSpec.FUEL_TANK_L)
        val km = odometer - full.odo
        val range = if (km > 20 && used > 0) left / (used / km) else null
        return FuelState(sinceKm, sinceLiters, left, range)
    }

    @Synchronized
    fun addFuel(liters: Double, price: Double, full: Boolean) {
        flush(System.currentTimeMillis())
        if (full) calibrateVe(liters)
        db.addFuel(System.currentTimeMillis(), odometer, liters, price, full, totalFuel)
        // The price paid at this station becomes the default for the next refuel
        if (price > 0) prefs.edit().putFloat("fuel_price", price.toFloat()).apply()
        fuelCache = null
    }

    @Synchronized
    fun deleteFuel(id: Long) {
        db.deleteFuel(id)
        fuelCache = null
    }

    /**
     * Newest first. For a full refuel after a previous full one:
     *   real L/100km     = (liters of this fill + partial fills in between) · 100 / km between full fills
     *   computed L/100km = (calc_total difference) · 100 / km
     */
    @Synchronized
    fun fuelList(): List<Map<String, Any?>> {
        val all = fuelEntries()
        val out = ArrayList<Map<String, Any?>>()
        var prevFull = -1
        for ((i, f) in all.withIndex()) {
            var real: Double? = null
            var computed: Double? = null
            if (f.full && prevFull >= 0) {
                val p = all[prevFull]
                val km = f.odo - p.odo
                if (km > 10) {
                    val liters = all.subList(prevFull + 1, i + 1).sumOf { it.liters }
                    real = liters * 100 / km
                    computed = (f.calcTotal - p.calcTotal) * 100 / km
                }
            }
            if (f.full) prevFull = i
            out.add(
                mapOf(
                    "id" to f.id,
                    "ts" to f.ts,
                    "odo" to f.odo,
                    "liters" to f.liters,
                    "price" to f.price,
                    "full" to f.full,
                    "real" to real,
                    "computed" to computed,
                ),
            )
        }
        return out.reversed()
    }

    /** Month stats + VE suggestion from the last full-to-full pair: VE_new = VE · real / computed. */
    @Synchronized
    fun fuelStats(): Map<String, Any?> {
        val now = Calendar.getInstance()
        val monthStart = Calendar.getInstance().apply {
            set(Calendar.DAY_OF_MONTH, 1)
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }
        val month = fuelEntries().filter { it.ts >= monthStart.timeInMillis }
        val cost = month.sumOf { it.liters * it.price }
        val liters = month.sumOf { it.liters }
        val km = db.kmSince(day(monthStart.timeInMillis)) + pendKm

        val pair = fuelList().firstOrNull { it["real"] != null && it["computed"] != null }
        val real = pair?.get("real") as Double?
        val computed = pair?.get("computed") as Double?
        val suggestedVe = if (real != null && computed != null && computed > 0) {
            (ve * real / computed).coerceIn(0.4, 1.2)
        } else {
            null
        }

        return mapOf(
            "monthCost" to cost,
            "monthLiters" to liters,
            "monthKm" to km,
            "costPerKm" to if (km > 1) cost / km else null,
            "month" to now.get(Calendar.MONTH) + 1,
            "lastReal" to real,
            "lastComputed" to computed,
            "suggestedVe" to suggestedVe,
            "ve" to ve,
        )
    }

    // ---------------------------------------------------------------- service

    private fun serviceKmLeft(key: String): Double? {
        val item = SERVICE.firstOrNull { it.key == key } ?: return null
        val lastOdo = prefs.getString("svc_${key}_odo", null)?.toDoubleOrNull() ?: return null
        val interval = prefs.getInt("svc_${key}_km", item.km)
        return lastOdo + interval - odometer
    }

    @Synchronized
    fun serviceList(): List<Map<String, Any?>> {
        val now = System.currentTimeMillis()
        return SERVICE.map { item ->
            val lastOdo = prefs.getString("svc_${item.key}_odo", null)?.toDoubleOrNull()
            val lastTs = prefs.getLong("svc_${item.key}_ts", 0L).takeIf { it > 0 }
            val km = prefs.getInt("svc_${item.key}_km", item.km)
            val months = prefs.getInt("svc_${item.key}_months", item.months)
            val dueTs = lastTs?.let {
                Calendar.getInstance().apply {
                    timeInMillis = it
                    add(Calendar.MONTH, months)
                }.timeInMillis
            }
            mapOf(
                "key" to item.key,
                "name" to item.name,
                "intervalKm" to km,
                "intervalMonths" to months,
                "lastOdo" to lastOdo,
                "lastTs" to lastTs,
                "kmLeft" to lastOdo?.let { it + km - odometer },
                "daysLeft" to dueTs?.let { ((it - now) / 86_400_000L).toInt() },
            )
        }
    }

    /** Marks the service done now; [odo] = null -> current odometer. */
    @Synchronized
    fun serviceDone(key: String, odo: Double?) {
        prefs.edit()
            .putString("svc_${key}_odo", (odo ?: odometer).toString())
            .putLong("svc_${key}_ts", System.currentTimeMillis())
            .apply()
    }

    @Synchronized
    fun setServiceInterval(key: String, km: Int, months: Int) {
        prefs.edit().putInt("svc_${key}_km", km).putInt("svc_${key}_months", months).apply()
    }

    // ---------------------------------------------------------------- VE auto-calibration

    /**
     * Full refuel after a previous full one: the liters filled now (+ partial refuels in between)
     * are what the engine really burned; the app computed totalFuel − prevFull.calcTotal.
     *   ratio = actual / computed;  VE_new = VE · ratio;  VE = 0.7 · VE + 0.3 · VE_new (smoothing).
     * Skipped below 5 computed liters or for ratios outside 0.6..1.5 (a not-really-full tank, a missed entry).
     * VE only drives the MAP speed-density formula; with a MAF sensor it has no effect.
     */
    private fun calibrateVe(litersNow: Double) {
        if (!prefs.getBoolean("ve_auto", true)) return
        val all = fuelEntries()
        val prevIndex = all.indexOfLast { it.full }
        if (prevIndex < 0) return
        val prev = all[prevIndex]
        val computed = totalFuel - prev.calcTotal
        val actual = litersNow + all.drop(prevIndex + 1).sumOf { it.liters }
        if (computed < 5.0) return
        val ratio = actual / computed
        if (ratio < 0.6 || ratio > 1.5) return
        val old = ve
        val smoothed = (0.7 * old + 0.3 * old * ratio).coerceIn(0.4, 1.2)
        prefs.edit()
            .putFloat("ve", smoothed.toFloat())
            .putFloat("ve_last_ratio", ratio.toFloat())
            .putLong("ve_auto_ts", System.currentTimeMillis())
            .apply()
    }

    /**
     * One-time, when the fuel formula started to include fuel trims: a VE that was already calibrated
     * against real refuels has the average trim baked in, so it is divided by it to avoid counting it twice:
     *   VE_new = VE / (1 + mean warm-idle LTFT / 100) over the last 60 days of health records.
     * Default VE (never calibrated) or no LTFT history -> unchanged.
     */
    private fun migrateVeForTrims() {
        if (prefs.getBoolean("ve_trim_migrated", false)) return
        val e = prefs.edit().putBoolean("ve_trim_migrated", true)
        val calibrated = prefs.getLong("ve_auto_ts", 0L) > 0 || prefs.contains("ve")
        if (calibrated) {
            try {
                val from = day(System.currentTimeMillis() - 60 * 86_400_000L)
                val ltft = db.health(from).mapNotNull { it["ltft"] as Double? }
                if (ltft.isNotEmpty()) {
                    val factor = 1 + ltft.average().coerceIn(-MAX_LTFT_MIGRATE, MAX_LTFT_MIGRATE) / 100
                    val old = prefs.getFloat("ve", 0.80f)
                    e.putFloat("ve", (old / factor).toFloat().coerceIn(0.4f, 1.2f))
                }
            } catch (ex: Exception) {
                android.util.Log.w("TripRecorder", "VE migration failed", ex)
            }
        }
        e.apply()
    }

    private const val MAX_LTFT_MIGRATE = 30.0

    // ---------------------------------------------------------------- oil top-ups

    /** Normal oil consumption per the owner's manual: up to 0.6 L per 1000 km. */
    private const val OIL_NORM_L_PER_1000 = 0.6

    private fun oilTopUpsRaw(): JSONArray = try {
        JSONArray(prefs.getString("oil_topups", "[]"))
    } catch (e: Exception) {
        JSONArray()
    }

    @Synchronized
    fun addOilTopUp(liters: Double) {
        val a = oilTopUpsRaw()
        a.put(JSONObject().put("ts", System.currentTimeMillis()).put("odo", odometer).put("liters", liters))
        prefs.edit().putString("oil_topups", a.toString()).apply()
    }

    @Synchronized
    fun deleteOilTopUp(ts: Long) {
        val a = oilTopUpsRaw()
        val out = JSONArray()
        for (i in 0 until a.length()) if (a.getJSONObject(i).getLong("ts") != ts) out.put(a.getJSONObject(i))
        prefs.edit().putString("oil_topups", out.toString()).apply()
    }

    /**
     * Top-ups since the last oil change and the consumption rate:
     *   per1000 = Σ liters / (odometer − oil change odo) · 1000, shown from 500 km on.
     */
    @Synchronized
    fun oilTopUps(): Map<String, Any?> {
        val changeOdo = prefs.getString("svc_oil_odo", null)?.toDoubleOrNull()
        val a = oilTopUpsRaw()
        val list = (0 until a.length()).map { a.getJSONObject(it) }
            .filter { changeOdo == null || it.getDouble("odo") >= changeOdo }
            .map { mapOf("ts" to it.getLong("ts"), "odo" to it.getDouble("odo"), "liters" to it.getDouble("liters")) }
        val liters = list.sumOf { it["liters"] as Double }
        val km = changeOdo?.let { odometer - it }
        return mapOf(
            "list" to list,
            "liters" to liters,
            "km" to km,
            "per1000" to if (km != null && km >= 500) liters / km * 1000 else null,
            "norm" to OIL_NORM_L_PER_1000,
        )
    }

    // ---------------------------------------------------------------- lists

    @Synchronized
    fun dailyList(days: Int): List<Map<String, Any?>> {
        flush(System.currentTimeMillis())
        val from = System.currentTimeMillis() - (days - 1) * 86_400_000L
        return db.daily(day(from))
    }

    /** Newest first; "state" = "active" (driving now), "paused" (ignition off, may still continue) or null. */
    @Synchronized
    fun tripList(limit: Int): List<Map<String, Any?>> {
        val now = System.currentTimeMillis()
        flush(now)
        val open = prefs.getLong("open_trip", -1L)
        val window = mergeMinutes * 60_000L
        return db.trips(limit).map { t ->
            if (t["id"] != open) return@map t
            val state = when {
                tripActive -> "active"
                prefs.getBoolean("open_trip_paused", false) && now - (t["end"] as Long) <= window -> "paused"
                else -> null
            }
            HashMap(t).apply { put("state", state) }
        }
    }

    @Synchronized
    fun accelList(): Map<String, Any?> = mapOf(
        "best100" to db.bestAccel(100),
        "best60" to db.bestAccel(60),
        "runs100" to db.accel(100, 20),
        "runs60" to db.accel(60, 20),
    )

    /** Shared DB for HealthMonitor (one SQLiteOpenHelper per file). */
    @Synchronized
    fun database(): CarDb? = if (initialized) db else null

    fun day(ts: Long): String = SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date(ts))
}

/** Chevrolet Spark (UzAuto) data from the owner's manual, section 11. */
object CarSpec {
    const val DISPLACEMENT_L = 1.249 // B12D2
    const val FUEL_TANK_L = 35.0

    private const val AFR = 14.7 // stoichiometric, gasoline
    private const val FUEL_DENSITY = 740.0 // g/L
    private const val AIR_MOLAR_MASS = 28.97 // g/mol
    private const val GAS_CONSTANT = 8.314 // J/(mol·K)

    /** Fuel trims beyond this are treated as garbage / an extreme fault and clamped. */
    private const val MAX_TRIM_PCT = 35.0

    /**
     * Fuel rate, L/h = MAF · 3600 / (AFR · density) · trim.
     * MAF sensor if present, else speed-density from MAP:
     *   IMAP = RPM · MAP(kPa) / IAT(K);  MAF(g/s) = IMAP / 120 · VE · Vd(L) · M_air / R
     * trim = 1 + (STFT + LTFT) / 100: the ECU injects that much more (or less) fuel than the
     * stoichiometric amount for the measured air, e.g. LTFT +20 % -> 20 % more fuel.
     */
    fun fuelRate(v: Map<String, Double>, ve: Double): Double? {
        val rpm = v["rpm"] ?: return null
        if (rpm < 300) return 0.0
        val maf = v["maf"] ?: run {
            val map = v["map"] ?: return null
            val iat = v["iat"] ?: return null
            val imap = rpm * map / (iat + 273.15)
            imap / 120 * ve * DISPLACEMENT_L * AIR_MOLAR_MASS / GAS_CONSTANT
        }
        return maf * 3600 / (AFR * FUEL_DENSITY) * trimFactor(v)
    }

    fun trimFactor(v: Map<String, Double>): Double {
        val trim = (v["stft"] ?: 0.0) + (v["ltft"] ?: 0.0)
        return 1 + trim.coerceIn(-MAX_TRIM_PCT, MAX_TRIM_PCT) / 100
    }
}
