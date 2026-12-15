package uz.kamol.car_launcher

import android.content.Context
import android.media.AudioManager
import android.media.ToneGenerator
import android.os.Handler
import android.os.Looper
import android.util.Log

/**
 * Car battery drain while the engine is off (ACC on, music playing). Fed with OBD samples
 * (ATRV = voltage on OBD pin 16, under the load of the head unit / amplifier, so ~0.1-0.2 V below rest).
 *
 * Level = how long the mean voltage over the last [WINDOW_MS] stayed below a threshold:
 *   1 WARN     < 12.1 V for 60 s  (~50 %): amber chip in the status bar, one beep
 *   2 CRITICAL < 11.9 V for 30 s  (~25 %): red overlay, launcher to front, 3 beeps, Telegram
 *   3 CUTOFF   < 11.7 V for 15 s  (starter may not crank): music paused, long beep, Telegram
 * A level goes down only after the mean stayed [RECOVER_V] above its threshold for [RECOVER_MS]
 * (pausing the music lifts the voltage a little: that alone must not clear the alarm at once).
 * Engine running (rpm > 400) or the alternator charging (> 13.0 V) or ignition OFF -> reset.
 *
 * Time left to the cutoff: least squares slope of the mean over the last 5 min,
 *   minutes = (U - 11.7) / (-dU/dt).
 */
object BatteryGuard {
    private const val TAG = "BatteryGuard"

    private val THRESHOLD_V = doubleArrayOf(0.0, 12.1, 11.9, 11.7)
    private val HOLD_MS = longArrayOf(0, 60_000, 30_000, 15_000)
    private const val CUTOFF_V = 11.7
    private const val RECOVER_V = 0.2
    private const val RECOVER_MS = 60_000L
    private const val WINDOW_MS = 10_000L
    private const val TREND_STEP_MS = 10_000L
    private const val TREND_SPAN_MS = 5 * 60_000L
    private const val TREND_MIN_SPAN_MS = 2 * 60_000L
    private const val ENGINE_RPM = 400.0
    private const val CHARGING_V = 13.0

    private var appContext: Context? = null
    private val main = Handler(Looper.getMainLooper())

    // --- state (guarded by this)
    private val window = ArrayDeque<Pair<Long, Double>>()
    private val trend = ArrayDeque<Pair<Long, Double>>()
    private val belowSince = arrayOfNulls<Long>(4)
    private var aboveSince: Long? = null
    private var level = 0
    private var mean: Double? = null
    private var minutes: Int? = null

    /** What the UI saw last: notify only when this changes. */
    private var published: Triple<Int, Long?, Int?> = Triple(0, null, null)

    fun init(context: Context) {
        synchronized(this) {
            if (appContext != null) return
            appContext = context.applicationContext
        }
        // Outside our lock: CarState calls listeners under its own lock
        CarState.addListener { on -> if (!on) reset() }
    }

    fun onSample(values: Map<String, Double>) {
        val volt = values["voltage"] ?: return
        val now = System.currentTimeMillis()
        val running = (values["rpm"] ?: 0.0) > ENGINE_RPM || volt > CHARGING_V
        if (running || !CarState.ignitionOn) {
            reset()
            return
        }
        var raisedTo = 0
        val changed = synchronized(this) {
            window.addLast(now to volt)
            while (window.first().first < now - WINDOW_MS) window.removeFirst()
            val m = window.sumOf { it.second } / window.size
            mean = m

            if (trend.isEmpty() || now - trend.last().first >= TREND_STEP_MS) {
                trend.addLast(now to m)
                while (trend.first().first < now - TREND_SPAN_MS) trend.removeFirst()
            }

            for (i in 1..3) {
                belowSince[i] = if (m < THRESHOLD_V[i]) belowSince[i] ?: now else null
            }
            // Up: the highest level whose condition held long enough
            val target = (3 downTo 1).firstOrNull { i -> belowSince[i]?.let { now - it >= HOLD_MS[i] } == true } ?: 0
            if (target > level) {
                level = target
                raisedTo = target
                aboveSince = null
            } else if (level > 0) {
                // Down: one step after a steady recovery
                if (m > THRESHOLD_V[level] + RECOVER_V) {
                    val since = aboveSince ?: now.also { aboveSince = it }
                    if (now - since >= RECOVER_MS) {
                        level--
                        aboveSince = null
                    }
                } else {
                    aboveSince = null
                }
            }
            minutes = if (level > 0) minutesLeft(m) else null
            changedLocked()
        }
        if (raisedTo > 0) onRaised(raisedTo)
        if (changed) CarState.notifyChanged()
    }

    fun reset() {
        val changed = synchronized(this) {
            window.clear()
            trend.clear()
            belowSince.fill(null)
            aboveSince = null
            level = 0
            mean = null
            minutes = null
            changedLocked()
        }
        if (changed) CarState.notifyChanged()
    }

    /** {level: 0..3, voltage: mean V or null, minutes: to the cutoff or null}. */
    @Synchronized
    fun snapshot(): Map<String, Any?> = mapOf(
        "level" to level,
        "voltage" to mean,
        "minutes" to minutes,
    )

    /** Caller holds the lock. The UI shows the voltage to 0.1 V. */
    private fun changedLocked(): Boolean {
        val now = Triple(level, if (level > 0) mean?.let { Math.round(it * 10) } else null, minutes)
        if (now == published) return false
        published = now
        return true
    }

    /** Caller holds the lock. */
    private fun minutesLeft(current: Double): Int? {
        if (trend.size < 3 || trend.last().first - trend.first().first < TREND_MIN_SPAN_MS) return null
        val t0 = trend.first().first
        val xs = trend.map { (it.first - t0) / 60_000.0 }
        val ys = trend.map { it.second }
        val mx = xs.average()
        val my = ys.average()
        val sxx = xs.sumOf { (it - mx) * (it - mx) }
        if (sxx == 0.0) return null
        val slope = xs.indices.sumOf { (xs[it] - mx) * (ys[it] - my) } / sxx // V per minute
        if (slope > -0.001) return null // flat or rising: no estimate
        return ((current - CUTOFF_V) / -slope).coerceIn(0.0, 999.0).toInt()
    }

    private fun onRaised(level: Int) {
        Log.i(TAG, "Battery level $level, ${snapshot()["voltage"]} V")
        val ctx = appContext ?: return
        main.post {
            when (level) {
                1 -> beep(1, 200)
                2 -> {
                    beep(3, 250)
                    SystemActions.bringLauncherToFront(ctx)
                }
                else -> {
                    MediaHub.pause()
                    beep(1, 1200)
                    SystemActions.bringLauncherToFront(ctx)
                }
            }
        }
    }

    /** Through the music stream: it is the one the driver hears in the car. */
    private fun beep(count: Int, durationMs: Int) {
        val tone = try {
            ToneGenerator(AudioManager.STREAM_MUSIC, 90)
        } catch (e: RuntimeException) {
            Log.w(TAG, "No tone generator", e)
            return
        }
        val gap = durationMs + 200L
        repeat(count) { i -> main.postDelayed({ tone.startTone(ToneGenerator.TONE_PROP_BEEP, durationMs) }, i * gap) }
        main.postDelayed({ tone.release() }, count * gap + 200)
    }
}
