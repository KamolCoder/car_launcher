package uz.kamol.car_launcher

import android.Manifest
import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.provider.Settings
import android.util.Log
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.LinearLayout
import android.widget.TextView
import kotlin.math.abs
import kotlin.math.asin
import kotlin.math.atan2
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.floor
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt

/** One camera from assets/radars/radars.csv (see tool/radars/convert.py). */
class RadarCam(
    val lat: Double,
    val lon: Double,
    /** 0 = radar, 1 = intelligent + radar, 2 = camera (red light / lanes). */
    val type: Int,
    val highway: Boolean,
    /** km/h, 0 = unknown. */
    val limit: Int,
    /** Degrees, -1 = unknown. */
    val facing: Int,
    val label: String,
) {
    val measuresSpeed get() = type != 2
}

/**
 * Camera database + "what is ahead of me" logic. Grid of 0.01° cells (~1.1 × 0.85 km) so a fix only
 * looks at a few dozen points out of ~3300.
 */
object RadarDb {
    private const val TAG = "RadarDb"
    private const val ASSET = "flutter_assets/assets/radars/radars.csv"

    @Volatile var count = 0
        private set
    private var grid: Map<Long, List<RadarCam>> = emptyMap()
    private var loaded = false

    private fun cell(lat: Double, lon: Double): Long =
        (floor(lat * 100).toLong() shl 32) or (floor(lon * 100).toLong() and 0xffffffffL)

    @Synchronized
    fun load(context: Context) {
        if (loaded) return
        loaded = true
        try {
            val map = HashMap<Long, MutableList<RadarCam>>()
            var n = 0
            context.assets.open(ASSET).bufferedReader().useLines { lines ->
                for (line in lines) {
                    val p = line.split(',', limit = 7)
                    if (p.size < 7) continue
                    val cam = RadarCam(
                        lat = p[0].toDoubleOrNull() ?: continue,
                        lon = p[1].toDoubleOrNull() ?: continue,
                        type = p[2].toIntOrNull() ?: 0,
                        highway = p[3] == "1",
                        limit = p[4].toIntOrNull() ?: 0,
                        facing = p[5].toIntOrNull() ?: -1,
                        label = p[6],
                    )
                    map.getOrPut(cell(cam.lat, cam.lon)) { mutableListOf() }.add(cam)
                    n++
                }
            }
            grid = map
            count = n
            Log.i(TAG, "Loaded $n cameras")
        } catch (e: Exception) {
            Log.w(TAG, "Cannot load $ASSET", e)
        }
    }

    /** Cameras within roughly [radiusM] (cell-based, the caller filters by distance). */
    fun near(lat: Double, lon: Double, radiusM: Double): List<RadarCam> {
        val dLat = (radiusM / 111_000.0 * 100).toInt() + 1
        val dLon = (radiusM / (111_000.0 * cos(Math.toRadians(lat))) * 100).toInt() + 1
        val ci = floor(lat * 100).toLong()
        val cj = floor(lon * 100).toLong()
        val out = ArrayList<RadarCam>()
        for (i in -dLat..dLat) for (j in -dLon..dLon) {
            grid[((ci + i) shl 32) or ((cj + j) and 0xffffffffL)]?.let { out.addAll(it) }
        }
        return out
    }

    fun distance(lat1: Double, lon1: Double, lat2: Double, lon2: Double): Double {
        val dLat = Math.toRadians(lat2 - lat1)
        val dLon = Math.toRadians(lon2 - lon1)
        val a = sin(dLat / 2) * sin(dLat / 2) +
            cos(Math.toRadians(lat1)) * cos(Math.toRadians(lat2)) * sin(dLon / 2) * sin(dLon / 2)
        return 6_371_000.0 * 2 * asin(sqrt(a))
    }

    fun bearing(lat1: Double, lon1: Double, lat2: Double, lon2: Double): Double {
        val p1 = Math.toRadians(lat1)
        val p2 = Math.toRadians(lat2)
        val dl = Math.toRadians(lon2 - lon1)
        val y = sin(dl) * cos(p2)
        val x = cos(p1) * sin(p2) - sin(p1) * cos(p2) * cos(dl)
        return (Math.toDegrees(atan2(y, x)) + 360) % 360
    }

    /** Smallest angle between two directions, 0..180. */
    fun angleDiff(a: Double, b: Double): Double {
        val d = abs(a - b) % 360
        return if (d > 180) 360 - d else d
    }
}

/** User settings for the radar (SharedPreferences "radar"). */
object RadarSettings {
    private const val PREFS = "radar"
    const val CAMERAS_OFF = 0
    const val CAMERAS_ICON = 1
    const val CAMERAS_SOUND = 2

    private fun prefs(c: Context) = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun enabled(c: Context) = prefs(c).getBoolean("enabled", true)
    fun cameras(c: Context) = prefs(c).getInt("cameras", CAMERAS_ICON)

    fun set(c: Context, key: String, value: Any?) {
        prefs(c).edit().apply {
            when (key) {
                "enabled" -> putBoolean("enabled", value as Boolean)
                "cameras" -> putInt("cameras", (value as Number).toInt())
            }
        }.apply()
        if (key == "enabled") {
            if (value == true) RadarService.ensureRunning(c) else c.stopService(Intent(c, RadarService::class.java))
        }
    }

    /** City/highway limits and tolerance from the car settings (TripRecorder prefs "logbook"). */
    fun limits(c: Context): Triple<Int, Int, Int> {
        val p = c.getSharedPreferences("logbook", Context.MODE_PRIVATE)
        return Triple(p.getInt("limit_city", 70), p.getInt("limit_highway", 100), p.getInt("tolerance", 5))
    }
}

/**
 * Location foreground service: on every GPS fix finds the nearest camera ahead and warns.
 * Started from the launcher's onResume (a location FGS may only start while the app is in the foreground).
 */
class RadarService : Service(), LocationListener {

    companion object {
        private const val TAG = "RadarService"
        private const val CHANNEL_ID = "radar"
        private const val NOTIFICATION_ID = 1003
        private const val SEARCH_M = 2000.0
        private const val AHEAD_DEG = 30.0
        private const val AXIS_DEG = 50.0

        /** Latest state for Flutter (the «Следующий радар» card). */
        @Volatile var state: Map<String, Any?> = mapOf("active" to false)
            private set

        fun ensureRunning(context: Context) {
            if (!RadarSettings.enabled(context)) return
            if (context.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED) return
            try {
                context.startForegroundService(Intent(context, RadarService::class.java))
            } catch (e: Exception) {
                Log.w(TAG, "Cannot start radar service", e)
            }
        }

        fun stateFor(context: Context): Map<String, Any?> = state + mapOf(
            "enabled" to RadarSettings.enabled(context),
            "cameras" to RadarSettings.cameras(context),
            "count" to RadarDb.count,
        )
    }

    private val handler = Handler(Looper.getMainLooper())
    private var locationManager: LocationManager? = null
    private var updating = false
    private var lastBearing: Float? = null
    private var lastBearingAt = 0L

    private var target: RadarCam? = null
    private var banner: RadarBanner? = null
    private var knock: KnockPlayer? = null

    private val ignitionListener: (Boolean) -> Unit = { handler.post { updateGps() } }
    private val visibilityListener: () -> Unit = { handler.post { banner?.refreshVisibility() } }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        if (!startInForeground()) {
            stopSelf()
            return
        }
        RadarDb.load(this)
        locationManager = getSystemService(LocationManager::class.java)
        banner = RadarBanner(this)
        knock = KnockPlayer(handler)
        CarState.addListener(ignitionListener)
        AppVisibility.addListener(visibilityListener)
        updateGps()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        handler.post { updateGps() }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        handler.removeCallbacksAndMessages(null)
        CarState.removeListener(ignitionListener)
        AppVisibility.removeListener(visibilityListener)
        stopGps()
        banner?.hide()
        banner = null
        knock?.release()
        knock = null
        state = mapOf("active" to false)
        super.onDestroy()
    }

    // ---------------------------------------------------------------- GPS

    /** GPS runs only while ignition is ON. */
    @SuppressLint("MissingPermission")
    private fun updateGps() {
        if (!RadarSettings.enabled(this)) {
            stopSelf()
            return
        }
        val want = CarState.ignitionOn &&
            checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
        if (want && !updating) {
            try {
                locationManager?.requestLocationUpdates(LocationManager.GPS_PROVIDER, 1000L, 0f, this, Looper.getMainLooper())
                updating = true
                state = mapOf("active" to true, "fix" to false)
            } catch (e: Exception) {
                Log.w(TAG, "Cannot request GPS", e)
            }
        } else if (!want && updating) {
            stopGps()
        }
    }

    private fun stopGps() {
        try {
            locationManager?.removeUpdates(this)
        } catch (e: Exception) {
            Log.w(TAG, "removeUpdates failed", e)
        }
        updating = false
        setTarget(null)
        state = mapOf("active" to false)
    }

    override fun onLocationChanged(location: Location) {
        try {
            process(location)
        } catch (e: Exception) {
            Log.w(TAG, "process failed", e)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
    override fun onProviderEnabled(provider: String) {}
    override fun onProviderDisabled(provider: String) {}

    // ---------------------------------------------------------------- logic

    private fun process(loc: Location) {
        val now = System.currentTimeMillis()
        val gpsKmh = if (loc.hasSpeed()) loc.speed * 3.6 else 0.0
        val kmh = ObdManager.liveSpeed() ?: gpsKmh
        // GPS bearing is noise below ~7 km/h: keep the last good one for 30 s (traffic lights)
        if (loc.hasBearing() && gpsKmh >= 7) {
            lastBearing = loc.bearing
            lastBearingAt = now
        }
        val heading = lastBearing?.takeIf { now - lastBearingAt < 30_000 }?.toDouble()

        var best: RadarCam? = null
        var bestD = Double.MAX_VALUE
        var bestRel = 0.0
        if (heading != null) {
            for (cam in RadarDb.near(loc.latitude, loc.longitude, SEARCH_M)) {
                val d = RadarDb.distance(loc.latitude, loc.longitude, cam.lat, cam.lon)
                if (d > SEARCH_M || d >= bestD) continue
                val brg = RadarDb.bearing(loc.latitude, loc.longitude, cam.lat, cam.lon)
                val rel = RadarDb.angleDiff(brg, heading)
                if (rel > AHEAD_DEG && d > 40) continue
                // Known direction: the camera must be on our road axis (either way: data differ on the convention)
                if (cam.facing >= 0) {
                    val axis = minOf(RadarDb.angleDiff(heading, cam.facing.toDouble()), RadarDb.angleDiff(heading, cam.facing + 180.0))
                    if (axis > AXIS_DEG) continue
                }
                if (cam.type == 2 && RadarSettings.cameras(this) == RadarSettings.CAMERAS_OFF) continue
                best = cam
                bestD = d
                bestRel = signedRel(brg, heading)
            }
        }

        val (city, highway, tolerance) = RadarSettings.limits(this)
        val cam = best
        if (cam == null) {
            setTarget(null)
            state = mapOf("active" to true, "fix" to true, "heading" to (heading != null), "speed" to kmh)
            return
        }
        val limit = if (cam.limit > 0) cam.limit else if (cam.highway) highway else city
        val over = cam.measuresSpeed && kmh > limit + tolerance
        val alertM = if (cam.highway) 700.0 else 400.0

        if (cam !== target) setTarget(cam)
        state = mapOf(
            "active" to true,
            "fix" to true,
            "heading" to true,
            "speed" to kmh,
            "next" to mapOf(
                "type" to cam.type,
                "distance" to bestD,
                "limit" to limit,
                "limitKnown" to (cam.limit > 0),
                "highway" to cam.highway,
                "label" to cam.label,
                "rel" to bestRel,
                "over" to over,
                "alert" to (bestD <= alertM),
            ),
        )

        if (bestD > alertM) {
            banner?.hide()
            knock?.stop()
            return
        }
        banner?.show(cam, bestD, limit, over)
        // Within the limit: silence. Above it: soft knocks until the speed drops, faster as the camera gets closer.
        val sound = cam.measuresSpeed || RadarSettings.cameras(this) == RadarSettings.CAMERAS_SOUND
        if (over && sound) knock?.start(intervalFor(bestD, alertM)) else knock?.stop()
    }

    /** 1.5 s between knocks at the warning distance down to 0.8 s in the last 150 m. */
    private fun intervalFor(distanceM: Double, alertM: Double): Long {
        val t = ((distanceM - 150) / (alertM - 150)).coerceIn(0.0, 1.0)
        return (800 + t * 700).toLong()
    }

    /** Relative bearing -180..180 (negative = to the left) for the card's arrow. */
    private fun signedRel(brg: Double, heading: Double): Double {
        var d = (brg - heading) % 360
        if (d > 180) d -= 360
        if (d < -180) d += 360
        return d
    }

    private fun setTarget(cam: RadarCam?) {
        target = cam
        if (cam == null) {
            banner?.hide()
            knock?.stop()
        }
    }

    private fun startInForeground(): Boolean {
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL_ID, "Радары", NotificationManager.IMPORTANCE_MIN),
        )
        val openApp = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = Notification.Builder(this, CHANNEL_ID)
            .setContentTitle("Car Launcher")
            .setContentText("Предупреждение о радарах включено")
            .setSmallIcon(android.R.drawable.ic_menu_mylocation)
            .setOngoing(true)
            .setContentIntent(openApp)
            .build()
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION)
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            true
        } catch (e: Exception) {
            Log.w(TAG, "startForeground (location) refused", e)
            false
        }
    }
}

/** Banner at the top of the screen over other apps (hidden while the launcher is visible: it has its own card). */
class RadarBanner(private val context: Context) {
    private val wm = context.getSystemService(WindowManager::class.java)
    private var view: LinearLayout? = null
    private var title: TextView? = null
    private var subtitle: TextView? = null
    private var wanted = false

    private fun dp(v: Float) = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, context.resources.displayMetrics)

    fun show(cam: RadarCam, distanceM: Double, limit: Int, over: Boolean) {
        wanted = true
        if (!refreshVisibility()) return
        val accent = when {
            over -> Color.rgb(0xFF, 0x45, 0x3A)
            cam.measuresSpeed -> Color.rgb(0xFF, 0xB0, 0x20)
            else -> Color.rgb(0x9A, 0xA4, 0xB5)
        }
        val what = when (cam.type) {
            0 -> "Радар"
            1 -> "Радар + камера"
            else -> "Камера"
        }
        val meters = ((distanceM / 10).roundToInt() * 10)
        title?.text = "⚠  $what · $meters м · $limit"
        title?.setTextColor(accent)
        subtitle?.text = cam.label
        (view?.background as? GradientDrawable)?.setStroke(dp(2f).toInt(), accent)
    }

    fun hide() {
        wanted = false
        remove()
    }

    /** Adds/removes the view for the current launcher visibility; returns true if the banner is on screen. */
    fun refreshVisibility(): Boolean {
        val can = wanted && !AppVisibility.launcherVisible && Settings.canDrawOverlays(context)
        if (!can) {
            remove()
            return false
        }
        if (view == null) add()
        return view != null
    }

    private fun add() {
        val box = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(18f).toInt(), dp(10f).toInt(), dp(18f).toInt(), dp(10f).toInt())
            background = GradientDrawable().apply {
                cornerRadius = dp(18f)
                setColor(Color.argb(235, 16, 20, 30))
            }
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        }
        title = TextView(context).apply {
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 22f)
            paint.isFakeBoldText = true
        }
        subtitle = TextView(context).apply {
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
            setTextColor(Color.argb(200, 255, 255, 255))
            maxLines = 1
            ellipsize = android.text.TextUtils.TruncateAt.END
            maxWidth = dp(520f).toInt()
        }
        box.addView(title)
        box.addView(subtitle)
        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
            y = dp(16f).toInt()
        }
        try {
            wm.addView(box, params)
            view = box
        } catch (e: Exception) {
            Log.w("RadarBanner", "Cannot add overlay", e)
            view = null
        }
    }

    private fun remove() {
        view?.let {
            try {
                wm.removeView(it)
            } catch (e: Exception) {
                Log.w("RadarBanner", "removeView failed", e)
            }
        }
        view = null
        title = null
        subtitle = null
    }
}

/**
 * Soft double knock «тук-тук» (synthesized: 600 Hz + a little 1.2 kHz, 2 ms attack, ~12 ms decay),
 * repeated every [intervalMs] while started. Quiet, short, no beeping; music keeps playing.
 */
class KnockPlayer(private val handler: Handler) {
    private val sampleRate = 44_100
    private var track: AudioTrack? = null
    private var intervalMs = 1500L
    private var running = false

    private val tick = object : Runnable {
        override fun run() {
            if (!running) return
            play()
            handler.postDelayed(this, intervalMs)
        }
    }

    private fun buildTrack(): AudioTrack? = try {
        val knockLen = (0.045 * sampleRate).toInt()
        val gap = (0.11 * sampleRate).toInt()
        val pcm = ShortArray(knockLen * 2 + gap)
        fun knockAt(offset: Int) {
            for (i in 0 until knockLen) {
                val t = i.toDouble() / sampleRate
                val env = minOf(1.0, t / 0.002) * exp(-t / 0.012)
                val v = (sin(2 * PI * 600 * t) + 0.3 * sin(2 * PI * 1200 * t)) / 1.3 * env * 0.4
                pcm[offset + i] = (v * Short.MAX_VALUE).toInt().toShort()
            }
        }
        knockAt(0)
        knockAt(knockLen + gap)
        AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build(),
            )
            .setAudioFormat(
                AudioFormat.Builder()
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setSampleRate(sampleRate)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                    .build(),
            )
            .setTransferMode(AudioTrack.MODE_STATIC)
            .setBufferSizeInBytes(pcm.size * 2)
            .build()
            .also { it.write(pcm, 0, pcm.size) }
    } catch (e: Exception) {
        Log.w("KnockPlayer", "Cannot create AudioTrack", e)
        null
    }

    private fun play() {
        val t = track ?: buildTrack().also { track = it } ?: return
        try {
            if (t.playState == AudioTrack.PLAYSTATE_PLAYING) t.stop()
            t.reloadStaticData()
            t.play()
        } catch (e: Exception) {
            Log.w("KnockPlayer", "play failed", e)
        }
    }

    /** Starts knocking (first knock right away) or just updates the interval if already running. */
    fun start(intervalMs: Long) {
        this.intervalMs = intervalMs
        if (running) return
        running = true
        handler.post(tick)
    }

    fun stop() {
        if (!running) return
        running = false
        handler.removeCallbacks(tick)
    }

    fun release() {
        stop()
        track?.release()
        track = null
    }
}
