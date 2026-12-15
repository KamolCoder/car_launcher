package uz.kamol.car_launcher

import android.content.Context
import android.content.SharedPreferences
import android.os.Handler
import android.os.Looper
import android.util.Log
import kotlin.math.roundToInt

/**
 * Parking battery guard: engine stopped, head unit on (ACC), music playing -> the 12 V battery drains.
 *
 * Input: battery voltage from the ELM327 (ATRV, OBD pin 16, works even when the ECU sleeps in ACC) and rpm.
 *  Engine running = rpm > 400, or voltage >= [RUNNING_V] (alternator charging; rpm is unknown in ACC).
 *
 *  Filtered voltage  = median of the last `hold` seconds (default 45 s) of engine-off samples: bass hits and
 *                      the starter dip are short and drop out; a level needs the median below its threshold,
 *                      i.e. at least half of the window.
 *  Levels            = WARNING at <= warnV (default 12.1 V ≈ 50 %), CRITICAL at <= critV (default 11.9 V);
 *                      back down only [HYSTERESIS_V] above the threshold.
 *  Charge, %         = resting-voltage table on (filtered + [LOAD_COMP_V]) — the 2-4 A load sags ~0.1 V:
 *                      11.8 V 0 %, 12.0 V 25 %, 12.2 V 50 %, 12.4 V 75 %, 12.7 V 100 %.
 *  Discharge rate    = least-squares slope of the filtered voltage over the last [TREND_WINDOW_MS] (one point
 *                      per 10 s), V/h; needs [TREND_MIN_MS] of data, otherwise the rate learned in past
 *                      sessions (EMA 0.7 old + 0.3 new) is used.
 *  Time to critical  = (filtered − critV) / rate.
 *
 * Every [LOG_EVERY_MS] while the engine is stopped one row goes to CarDb.battery_log (kept [LOG_KEEP_DAYS] days).
 * Called on the OBD worker thread; snapshot() from any thread. Alerts run on the main thread (BatteryAlerter).
 */
object BatteryGuard {

    enum class Level { NORMAL, WARNING, CRITICAL }

    private const val TAG = "BatteryGuard"
    private const val PREFS = "battery"

    const val DEFAULT_WARN_V = 12.1
    const val DEFAULT_CRIT_V = 11.9
    const val DEFAULT_HOLD_S = 45

    private const val RUNNING_V = 13.3
    private const val HYSTERESIS_V = 0.1
    private const val LOAD_COMP_V = 0.1
    private const val TREND_WINDOW_MS = 15 * 60_000L
    private const val TREND_MIN_MS = 5 * 60_000L
    private const val TREND_STEP_MS = 10_000L
    private const val LOG_EVERY_MS = 30_000L
    private const val LOG_KEEP_DAYS = 30
    private const val STALE_MS = 3 * 60_000L

    private const val SURFACE_CHARGE_MS = 5 * 60_000L

    /** A learned rate needs this long a parked session. */
    private const val LEARN_MIN_MS = 10 * 60_000L

    /** Reminders while the level holds (unless snoozed). */
    private const val WARNING_REPEAT_MS = 15 * 60_000L
    private const val CRITICAL_REPEAT_MS = 5 * 60_000L

    /** Auto-pause (setting) after this long at CRITICAL with music still playing. */
    private const val AUTO_PAUSE_AFTER_MS = 5 * 60_000L

    private val SOC_TABLE = listOf(11.8 to 0.0, 12.0 to 25.0, 12.2 to 50.0, 12.4 to 75.0, 12.7 to 100.0)

    private class Sample(val ts: Long, val v: Double)

    private var prefs: SharedPreferences? = null
    private var alerter: BatteryAlerter? = null
    private val main = Handler(Looper.getMainLooper())

    // --- session state (guarded by this)
    private val window = ArrayDeque<Sample>()
    private val trend = ArrayDeque<Sample>()
    private var engineOffSince = 0L
    @Volatile
    private var lastSampleTs = 0L
    private var lastTrendTs = 0L
    private var lastLogTs = 0L
    private var filtered: Double? = null
    private var level = Level.NORMAL
    private var levelSince = 0L
    private var lastAlertTs = 0L
    private var snoozeUntil = 0L
    private var autoPaused = false
    private var firstTrend: Sample? = null

    @Synchronized
    fun init(context: Context) {
        if (prefs != null) return
        val app = context.applicationContext
        prefs = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        alerter = BatteryAlerter(app)
        // Ignition (head-unit power) off: the alert has no one to talk to; a new parking session starts next time
        CarState.addListener { on -> if (!on) reset() }
    }

    // ---------------------------------------------------------------- settings

    private fun p() = prefs

    val enabled: Boolean get() = p()?.getBoolean("enabled", true) ?: true
    val warnV: Double get() = p()?.getFloat("warn_v", DEFAULT_WARN_V.toFloat())?.toDouble() ?: DEFAULT_WARN_V
    val critV: Double get() = p()?.getFloat("crit_v", DEFAULT_CRIT_V.toFloat())?.toDouble() ?: DEFAULT_CRIT_V
    private val holdMs: Long get() = (p()?.getInt("hold_s", DEFAULT_HOLD_S) ?: DEFAULT_HOLD_S) * 1000L
    val voice: Boolean get() = p()?.getBoolean("voice", true) ?: true
    private val autoPause: Boolean get() = p()?.getBoolean("auto_pause", false) ?: false

    /** Learned discharge rate, V/h (positive = falling), 0 = unknown. */
    private val learnedRate: Double get() = p()?.getFloat("learned_rate", 0f)?.toDouble() ?: 0.0

    fun settings(): Map<String, Any?> = mapOf(
        "batEnabled" to enabled,
        "batWarnV" to warnV,
        "batCritV" to critV,
        "batHoldS" to (holdMs / 1000).toInt(),
        "batVoice" to voice,
        "batAutoPause" to autoPause,
    )

    /** Keys as in [settings]; critV is kept at least 0.1 V below warnV. */
    fun setSetting(key: String, value: Any?) {
        val e = p()?.edit() ?: return
        when (key) {
            "batEnabled" -> e.putBoolean("enabled", value as Boolean)
            "batWarnV" -> {
                val w = (value as Number).toDouble().coerceIn(11.5, 12.6)
                e.putFloat("warn_v", w.toFloat())
                if (critV > w - 0.1) e.putFloat("crit_v", (w - 0.1).toFloat())
            }
            "batCritV" -> e.putFloat("crit_v", (value as Number).toDouble().coerceIn(11.3, warnV - 0.1).toFloat())
            "batHoldS" -> e.putInt("hold_s", (value as Number).toInt().coerceIn(10, 300))
            "batVoice" -> e.putBoolean("voice", value as Boolean)
            "batAutoPause" -> e.putBoolean("auto_pause", value as Boolean)
            else -> return
        }
        e.apply()
        if (key == "batEnabled" && value == false) reset()
    }

    // ---------------------------------------------------------------- samples

    fun onSample(values: Map<String, Double>) {
        val volt = values["voltage"] ?: return
        val now = System.currentTimeMillis()
        val rpm = values["rpm"]
        val running = (rpm != null && rpm > 400) || volt >= RUNNING_V
        var logVolt: Double? = null
        val action = synchronized(this) {
            lastSampleTs = now
            if (running) {
                if (engineOffSince != 0L) endSession(now)
                return
            }
            if (engineOffSince == 0L) engineOffSince = now
            window.addLast(Sample(now, volt))
            prune(window, now - holdMs)
            val f = median(window)
            filtered = f
            if (now - lastTrendTs >= TREND_STEP_MS) {
                lastTrendTs = now
                val s = Sample(now, f)
                // Learning skips the surface-charge drop of the first minutes after the engine stops
                if (firstTrend == null && now - engineOffSince >= SURFACE_CHARGE_MS) firstTrend = s
                trend.addLast(s)
                prune(trend, now - TREND_WINDOW_MS)
            }
            if (now - lastLogTs >= LOG_EVERY_MS) {
                lastLogTs = now
                logVolt = f
            }
            if (enabled) evaluate(now, f) else null
        }
        // Outside our lock: TripRecorder.database() takes TripRecorder's lock, which calls us under it
        logVolt?.let { log(now, it, rpm) }
        if (action != null) {
            main.post(action)
            // OBD went silent (adapter lost, app killed the session): drop the banner instead of freezing it
            main.removeCallbacks(staleCheck)
            main.postDelayed(staleCheck, STALE_MS)
        }
    }

    private val staleCheck = Runnable {
        if (System.currentTimeMillis() - lastSampleTs >= STALE_MS) alerter?.hide()
    }

    /** Caller holds the lock. Returns a UI action for the main thread, or null. */
    private fun evaluate(now: Long, f: Double): Runnable? {
        // Debounce: the window must already cover the hold time of this parking session
        if (now - engineOffSince < holdMs) return null
        val w = warnV
        val c = critV
        val prev = level
        val next = when (level) {
            Level.NORMAL -> when {
                f <= c -> Level.CRITICAL
                f <= w -> Level.WARNING
                else -> Level.NORMAL
            }
            Level.WARNING -> when {
                f <= c -> Level.CRITICAL
                f >= w + HYSTERESIS_V -> Level.NORMAL
                else -> Level.WARNING
            }
            Level.CRITICAL -> when {
                f >= w + HYSTERESIS_V -> Level.NORMAL
                f >= c + HYSTERESIS_V -> Level.WARNING
                else -> Level.CRITICAL
            }
        }
        val raised = next.ordinal > level.ordinal
        if (next != level) {
            level = next
            levelSince = now
            autoPaused = false
            if (raised) snoozeUntil = 0L
        }
        if (level == Level.NORMAL) return if (prev != Level.NORMAL) hideAction() else null

        val info = alertInfo(now)
        val playing = MediaHub.isPlaying()
        if (level == Level.CRITICAL && autoPause && playing && !autoPaused && now - levelSince >= AUTO_PAUSE_AFTER_MS) {
            autoPaused = true
            lastAlertTs = now
            return Runnable {
                MediaHub.pause()
                alerter?.show(info, playing = false, speak = voice, autoPaused = true)
            }
        }
        val repeat = if (level == Level.CRITICAL) CRITICAL_REPEAT_MS else WARNING_REPEAT_MS
        val due = raised || (now >= snoozeUntil && now - lastAlertTs >= repeat)
        if (!due) {
            // Keep the numbers on a visible banner fresh
            return Runnable { alerter?.update(info, playing) }
        }
        lastAlertTs = now
        return Runnable { alerter?.show(info, playing, speak = voice, autoPaused = false) }
    }

    private fun hideAction() = Runnable { alerter?.hide() }

    /** Caller holds the lock. */
    private fun alertInfo(now: Long): BatteryAlerter.Info = BatteryAlerter.Info(
        critical = level == Level.CRITICAL,
        voltage = filtered ?: 0.0,
        percent = percent(filtered),
        minutesLeft = minutesToCritical(now),
    )

    /** Engine started: learn this session's rate, clear alerts. Caller holds the lock. */
    private fun endSession(now: Long) {
        learnRate(now)
        clearSession()
        main.post(hideAction())
    }

    /** Ignition off or guard disabled. */
    fun reset() {
        synchronized(this) {
            learnRate(System.currentTimeMillis())
            clearSession()
        }
        main.post(hideAction())
    }

    /** Called on the main thread by the alert buttons. */
    fun snooze() {
        synchronized(this) {
            snoozeUntil = System.currentTimeMillis() + if (level == Level.CRITICAL) CRITICAL_REPEAT_MS else WARNING_REPEAT_MS
        }
        alerter?.hide()
    }

    fun pauseMusic() {
        MediaHub.pause()
        snooze()
    }

    private fun clearSession() {
        window.clear()
        trend.clear()
        firstTrend = null
        engineOffSince = 0L
        lastTrendTs = 0L
        filtered = null
        level = Level.NORMAL
        levelSince = 0L
        lastAlertTs = 0L
        snoozeUntil = 0L
        autoPaused = false
    }

    // ---------------------------------------------------------------- estimates

    /** Live slope if the trend window is long enough, else the learned one. V/h, positive = falling. */
    private fun rate(now: Long): Double? {
        val live = liveRate()
        if (live != null) return live
        return learnedRate.takeIf { it > 0 && engineOffSince != 0L && now - engineOffSince >= 60_000L }
    }

    /** Least squares over [trend]: slope = Σ(t−t̄)(v−v̄) / Σ(t−t̄)², converted to V/h and negated. */
    private fun liveRate(): Double? {
        if (trend.size < 3 || trend.last().ts - trend.first().ts < TREND_MIN_MS) return null
        val t0 = trend.first().ts
        val ts = trend.map { (it.ts - t0) / 3_600_000.0 }
        val vs = trend.map { it.v }
        val tm = ts.average()
        val vm = vs.average()
        var num = 0.0
        var den = 0.0
        for (i in ts.indices) {
            num += (ts[i] - tm) * (vs[i] - vm)
            den += (ts[i] - tm) * (ts[i] - tm)
        }
        if (den <= 0) return null
        return -num / den
    }

    private fun minutesToCritical(now: Long): Double? {
        val f = filtered ?: return null
        val r = rate(now) ?: return null
        if (r < 0.005) return null // flat or rising: no meaningful estimate
        val c = critV
        if (f <= c) return 0.0
        return ((f - c) / r * 60).coerceAtMost(24 * 60.0)
    }

    /** Session average (first to last trend point), EMA into prefs. Caller holds the lock. */
    private fun learnRate(now: Long) {
        val first = firstTrend ?: return
        val last = trend.lastOrNull() ?: return
        val span = last.ts - first.ts
        if (span < LEARN_MIN_MS || now - last.ts > STALE_MS) return
        val r = (first.v - last.v) / (span / 3_600_000.0)
        if (r !in 0.01..2.0) return
        val old = learnedRate
        val next = if (old > 0) 0.7 * old + 0.3 * r else r
        p()?.edit()?.putFloat("learned_rate", next.toFloat())?.apply()
    }

    fun percent(v: Double?): Int? {
        v ?: return null
        val x = v + LOAD_COMP_V
        if (x <= SOC_TABLE.first().first) return 0
        if (x >= SOC_TABLE.last().first) return 100
        for (i in 1 until SOC_TABLE.size) {
            val (v1, p1) = SOC_TABLE[i]
            if (x <= v1) {
                val (v0, p0) = SOC_TABLE[i - 1]
                return (p0 + (x - v0) / (v1 - v0) * (p1 - p0)).roundToInt()
            }
        }
        return 100
    }

    // ---------------------------------------------------------------- log

    private fun log(now: Long, volt: Double, rpm: Double?) {
        try {
            val db = TripRecorder.database() ?: return
            db.addBatteryLog(now, volt, rpm, MediaHub.isPlaying(), synchronized(this) { level.ordinal })
            if (now % (60 * 60_000L) < LOG_EVERY_MS) db.pruneBatteryLog(now - LOG_KEEP_DAYS * 86_400_000L)
        } catch (e: Exception) {
            Log.w(TAG, "log failed", e)
        }
    }

    fun history(hours: Int): List<Map<String, Any?>> =
        TripRecorder.database()?.batteryLog(System.currentTimeMillis() - hours * 3_600_000L) ?: emptyList()

    // ---------------------------------------------------------------- snapshot

    @Synchronized
    fun snapshot(): Map<String, Any?> {
        val now = System.currentTimeMillis()
        val parked = engineOffSince != 0L && now - lastSampleTs < STALE_MS
        return mapOf(
            "enabled" to enabled,
            "parked" to parked,
            "level" to if (parked) level.name.lowercase() else "normal",
            "voltage" to if (parked) filtered else null,
            "percent" to if (parked) percent(filtered) else null,
            "rate" to if (parked) rate(now) else null,
            "rateLive" to (parked && liveRate() != null),
            "minutesLeft" to if (parked) minutesToCritical(now) else null,
            "parkedMin" to if (parked) (now - engineOffSince) / 60_000.0 else null,
            "learnedRate" to learnedRate.takeIf { it > 0 },
            "warnV" to warnV,
            "critV" to critV,
        )
    }

    // ---------------------------------------------------------------- helpers

    private fun prune(q: ArrayDeque<Sample>, before: Long) {
        while (q.size > 1 && q.first().ts < before) q.removeFirst()
    }

    private fun median(q: ArrayDeque<Sample>): Double {
        val xs = q.map { it.v }.sorted()
        return if (xs.size % 2 == 1) xs[xs.size / 2] else (xs[xs.size / 2 - 1] + xs[xs.size / 2]) / 2
    }
}
