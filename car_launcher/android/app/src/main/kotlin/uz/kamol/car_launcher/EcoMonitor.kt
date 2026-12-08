package uz.kamol.car_launcher

/**
 * Driving-style score over the last [WINDOW_MS] (20 min), recomputed every [RECALC_MS] (60 s).
 *
 *  Eco (60 %):     r = actual L/100km / expected(avg speed);  r <= 1.0 -> 100, r >= 1.5 -> 0, linear.
 *  Smooth (40 %):  100 − 8·(harsh accel per 10 km) − 8·(harsh brake per 10 km) − 100·(share of time > 3500 rpm).
 *  Score = 0.6·Eco + 0.4·Smooth.  Needs >= [MIN_KM] in the window.
 *
 *  Harsh accel: > +9 km/h per second, harsh brake: < −11 km/h per second (speed ~1 s apart),
 *  one event per manoeuvre (re-armed when the rate drops back under half the threshold).
 */
object EcoMonitor {

    private const val WINDOW_MS = 20 * 60_000L
    private const val RECALC_MS = 60_000L
    private const val MIN_KM = 2.0
    private const val HARSH_ACCEL = 9.0   // km/h per s
    private const val HARSH_BRAKE = -11.0 // km/h per s
    private const val HIGH_RPM = 3500.0

    /** Expected L/100km by average speed (km/h): Spark 1.25 MT, urban 6.6 / extra-urban ~4.8. */
    private val EXPECTED = listOf(10.0 to 9.0, 25.0 to 6.6, 60.0 to 4.8, 90.0 to 5.2, 120.0 to 6.5)

    private class Slice(
        val ts: Long,
        val sec: Double,
        val km: Double,
        val liters: Double,
        val highRpmSec: Double,
        val accel: Int,
        val brake: Int,
    )

    private val slices = ArrayDeque<Slice>()
    private val speeds = ArrayDeque<Pair<Long, Double>>()
    private var lastTs = 0L
    private var lastSpeed = 0.0
    private var accelArmed = true
    private var brakeArmed = true
    private var result: Map<String, Any?>? = null
    private var lastCalc = 0L

    /** Harsh events since app start; TripRecorder takes the difference over a trip. */
    @Volatile var totalAccel = 0
        private set
    @Volatile var totalBrake = 0
        private set

    @Synchronized
    fun onSample(v: Map<String, Double>, speedTs: Long?) {
        if (speedTs == null) return
        val speed = v["speed"] ?: return
        val rpm = v["rpm"] ?: 0.0

        var accel = 0
        var brake = 0
        speeds.addLast(speedTs to speed)
        while (speeds.size > 2 && speedTs - speeds[1].first >= 1_000) speeds.removeFirst()
        val (t0, v0) = speeds.first()
        val span = (speedTs - t0) / 1000.0
        if (span in 0.7..3.0) {
            val rate = (speed - v0) / span
            if (rate > HARSH_ACCEL && accelArmed) {
                accel = 1
                accelArmed = false
            } else if (rate < HARSH_ACCEL / 2) {
                accelArmed = true
            }
            if (rate < HARSH_BRAKE && brakeArmed) {
                brake = 1
                brakeArmed = false
            } else if (rate > HARSH_BRAKE / 2) {
                brakeArmed = true
            }
        }

        totalAccel += accel
        totalBrake += brake

        val dt = if (lastTs == 0L) 0.0 else (speedTs - lastTs) / 1000.0
        if (dt in 0.0..5.0) {
            val km = (speed + lastSpeed) / 2 * dt / 3600
            val liters = (v["fuelRate"] ?: 0.0) * dt / 3600
            slices.addLast(Slice(speedTs, dt, km, liters, if (rpm > HIGH_RPM) dt else 0.0, accel, brake))
        }
        lastTs = speedTs
        lastSpeed = speed

        while (slices.isNotEmpty() && slices.first().ts < speedTs - WINDOW_MS) slices.removeFirst()
        if (speedTs - lastCalc >= RECALC_MS) {
            lastCalc = speedTs
            result = compute()
        }
    }

    private fun compute(): Map<String, Any?>? {
        val sec = slices.sumOf { it.sec }
        val km = slices.sumOf { it.km }
        if (km < MIN_KM || sec <= 0) return null
        val liters = slices.sumOf { it.liters }
        val accel = slices.sumOf { it.accel }
        val brake = slices.sumOf { it.brake }
        val highShare = slices.sumOf { it.highRpmSec } / sec

        val avgSpeed = km / (sec / 3600)
        val l100 = liters / km * 100
        val expected = expected(avgSpeed)
        val (eco, smooth, score) = parts(km, sec, liters, accel, brake, highShare * sec)
        return mapOf(
            "score" to score,
            "eco" to eco,
            "smooth" to smooth,
            "l100" to l100,
            "expected" to expected,
            "km" to km,
            "minutes" to sec / 60,
            "avgSpeed" to avgSpeed,
            "harshAccel" to accel,
            "harshBrake" to brake,
            "highRpmPct" to highShare * 100,
        )
    }

    /** (eco, smooth, score) by the formulas in the class comment. */
    private fun parts(km: Double, sec: Double, liters: Double, accel: Int, brake: Int, highRpmSec: Double): Triple<Double, Double, Double> {
        val r = liters / km * 100 / expected(km / (sec / 3600))
        val eco = ((1.5 - r) / 0.5 * 100).coerceIn(0.0, 100.0)
        val smooth = (100 - 8 * accel * 10 / km - 8 * brake * 10 / km - 100 * highRpmSec / sec).coerceIn(0.0, 100.0)
        return Triple(eco, smooth, 0.6 * eco + 0.4 * smooth)
    }

    /** Style score for a whole trip (same formula as the 20-min window); null under [MIN_KM]. */
    fun tripScore(km: Double, sec: Double, liters: Double, accel: Int, brake: Int, highRpmSec: Double): Double? =
        if (km < MIN_KM || sec <= 0) null else parts(km, sec, liters, accel, brake, highRpmSec).third

    private fun expected(speed: Double): Double {
        if (speed <= EXPECTED.first().first) return EXPECTED.first().second
        for (i in 1 until EXPECTED.size) {
            val (x1, y1) = EXPECTED[i]
            if (speed <= x1) {
                val (x0, y0) = EXPECTED[i - 1]
                return y0 + (speed - x0) / (x1 - x0) * (y1 - y0)
            }
        }
        return EXPECTED.last().second
    }

    @Synchronized
    fun snapshot(): Map<String, Any?>? = result?.let { HashMap(it) }
}
