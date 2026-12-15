package uz.kamol.car_launcher

import android.Manifest
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/**
 * Platform channels shared by MainActivity (home screen) and DashboardActivity (split-screen copy).
 * Each activity has its own Flutter engine, so every listener is per instance.
 */
abstract class BaseCarActivity : FlutterActivity() {

    companion object {
        private const val MEDIA_CHANNEL = "car_launcher/media"
        private const val MEDIA_STATE_CHANNEL = "car_launcher/media_state"
        private const val SYSTEM_CHANNEL = "car_launcher/system"
        private const val IGNITION_CHANNEL = "car_launcher/ignition"
        private const val OBD_CHANNEL = "car_launcher/obd"
        private const val OBD_STATE_CHANNEL = "car_launcher/obd_state"
        private const val LOG_CHANNEL = "car_launcher/log"
        private const val VOICE_CHANNEL = "car_launcher/voice"
        private val LOG_MUTATIONS = setOf(
            "setSetting", "setOdometer", "addFuel", "deleteFuel", "serviceDone", "setServiceInterval",
            "baselineStart", "baselineClear", "addOilTopUp", "deleteOilTopUp",
        )
        private const val REQUEST_BLUETOOTH = 4201
        private const val REQUEST_NOTIFICATIONS = 4202
    }

    /** True for the split-screen dashboard. */
    protected abstract val isDashboard: Boolean

    private var carSink: EventChannel.EventSink? = null
    private var mediaListener: ((Map<String, Any?>) -> Unit)? = null
    private var obdListener: ((Map<String, Any?>) -> Unit)? = null
    private var voiceListener: ((Int) -> Unit)? = null

    private val ignitionListener: (Boolean) -> Unit = { on ->
        runOnUiThread {
            applyScreenFlags(on)
            onIgnitionChanged(on)
            carSink?.success(CarState.snapshot())
        }
    }

    private val batteryListener: () -> Unit = {
        runOnUiThread { carSink?.success(CarState.snapshot()) }
    }

    protected open fun onIgnitionChanged(on: Boolean) {}

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        EventLog.init(this)
        MediaHub.init(this)
        TripRecorder.init(this)
        HealthMonitor.init(this)
        BatteryGuard.init(this)
        NetMonitor.init(this)
        ObdManager.init(this)
        CarState.readBattery(this)
        CarState.addListener(ignitionListener)
        CarState.addBatteryListener(batteryListener)
        CarModeService.start(this, fromBoot = false)
        applyScreenFlags(CarState.ignitionOn)
        requestNotificationsOnce()
    }

    /** Android 13+: the battery warning is also a heads-up notification. Asked once; Settings can grant later. */
    private fun requestNotificationsOnce() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == android.content.pm.PackageManager.PERMISSION_GRANTED) return
        val p = getSharedPreferences("battery", MODE_PRIVATE)
        if (p.getBoolean("notif_asked", false)) return
        p.edit().putBoolean("notif_asked", true).apply()
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQUEST_NOTIFICATIONS)
    }

    override fun onResume() {
        super.onResume()
        MediaHub.refresh() // user may have just granted notification access
        CarState.readBattery(this)
        ObdManager.refresh() // Bluetooth permission may have just been granted
        applyScreenFlags(CarState.ignitionOn)
        AppVisibility.setLauncherVisible(true)
        WakeWord.ensureRunning(this) // a microphone service may only start while we are in the foreground
        RadarService.ensureRunning(this) // same for a location service
    }

    override fun onPause() {
        AppVisibility.setLauncherVisible(false)
        super.onPause()
    }

    override fun onDestroy() {
        CarState.removeListener(ignitionListener)
        CarState.removeBatteryListener(batteryListener)
        mediaListener?.let { MediaHub.removeStateListener(it) }
        mediaListener = null
        obdListener?.let { ObdManager.removeListener(it) }
        obdListener = null
        voiceListener?.let { VoiceBus.removeListener(it) }
        voiceListener = null
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        MethodChannel(messenger, MEDIA_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "play" -> MediaHub.play()
                "pause" -> MediaHub.pause()
                "toggle" -> MediaHub.toggle()
                "next" -> MediaHub.next()
                "previous" -> MediaHub.previous()
                "seekTo" -> MediaHub.seekTo((call.argument<Number>("positionMs") ?: 0).toLong())
                "startYandex" -> MediaHub.ensureYandexPlaying()
                else -> {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
            }
            result.success(null)
        }

        EventChannel(messenger, MEDIA_STATE_CHANNEL).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                mediaListener?.let { MediaHub.removeStateListener(it) }
                val listener: (Map<String, Any?>) -> Unit = { state -> runOnUiThread { events.success(state) } }
                mediaListener = listener
                MediaHub.addStateListener(listener)
                MediaHub.refresh()
                events.success(MediaHub.snapshot())
            }

            override fun onCancel(arguments: Any?) {
                mediaListener?.let { MediaHub.removeStateListener(it) }
                mediaListener = null
            }
        })

        // Map: {on: Boolean, level: Int (0..100, -1 unknown), charging: Boolean}
        EventChannel(messenger, IGNITION_CHANNEL).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                carSink = events
                events.success(CarState.snapshot())
            }

            override fun onCancel(arguments: Any?) {
                carSink = null
            }
        })

        // Int: launcher page requested by a voice command
        EventChannel(messenger, VOICE_CHANNEL).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                voiceListener?.let { VoiceBus.removeListener(it) }
                val listener: (Int) -> Unit = { page ->
                    runOnUiThread {
                        VoiceBus.pendingPage = null
                        events.success(page)
                    }
                }
                voiceListener = listener
                VoiceBus.addListener(listener)
                VoiceBus.pendingPage?.let {
                    VoiceBus.pendingPage = null
                    events.success(it)
                }
            }

            override fun onCancel(arguments: Any?) {
                voiceListener?.let { VoiceBus.removeListener(it) }
                voiceListener = null
            }
        })

        // Map: see ObdManager.snapshot()
        EventChannel(messenger, OBD_STATE_CHANNEL).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                obdListener?.let { ObdManager.removeListener(it) }
                val listener: (Map<String, Any?>) -> Unit = { state -> runOnUiThread { events.success(state) } }
                obdListener = listener
                ObdManager.addListener(listener)
                events.success(ObdManager.snapshot())
            }

            override fun onCancel(arguments: Any?) {
                obdListener?.let { ObdManager.removeListener(it) }
                obdListener = null
            }
        })

        MethodChannel(messenger, OBD_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "pairedDevices" -> result.success(ObdManager.pairedDevices())
                "selectDevice" -> {
                    val address = call.argument<String>("address")
                    if (address == null) {
                        result.error("bad_args", "address is required", null)
                        return@setMethodCallHandler
                    }
                    ObdManager.selectDevice(address, call.argument<String>("name") ?: address)
                    result.success(null)
                }
                "connect" -> {
                    ObdManager.connectNow()
                    result.success(null)
                }
                "disconnect" -> {
                    ObdManager.disconnect()
                    result.success(null)
                }
                "readDtc" -> {
                    ObdManager.readDtc()
                    result.success(null)
                }
                "clearDtc" -> {
                    ObdManager.clearDtc()
                    result.success(null)
                }
                "requestPermission" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        requestPermissions(arrayOf(Manifest.permission.BLUETOOTH_CONNECT), REQUEST_BLUETOOTH)
                    }
                    result.success(null)
                }
                "openBluetoothSettings" -> {
                    startActivity(Intent(Settings.ACTION_BLUETOOTH_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        // Logbook: odometer, trips, refuels, service, 0-100, settings (TripRecorder)
        MethodChannel(messenger, LOG_CHANNEL).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "summary" -> result.success(TripRecorder.liveSnapshot())
                    "settings" -> result.success(TripRecorder.settings())
                    "setSetting" -> {
                        TripRecorder.setSetting(call.argument<String>("key")!!, call.argument<Any>("value"))
                        result.success(null)
                    }
                    "setOdometer" -> {
                        TripRecorder.setOdometer(call.argument<Number>("km")!!.toDouble())
                        result.success(null)
                    }
                    "addFuel" -> {
                        TripRecorder.addFuel(
                            call.argument<Number>("liters")!!.toDouble(),
                            call.argument<Number>("price")?.toDouble() ?: 0.0,
                            call.argument<Boolean>("full") ?: false,
                        )
                        result.success(null)
                    }
                    "deleteFuel" -> {
                        TripRecorder.deleteFuel(call.argument<Number>("id")!!.toLong())
                        result.success(null)
                    }
                    "fuelList" -> result.success(TripRecorder.fuelList())
                    "fuelStats" -> result.success(TripRecorder.fuelStats())
                    "serviceList" -> result.success(TripRecorder.serviceList())
                    "serviceDone" -> {
                        TripRecorder.serviceDone(call.argument<String>("key")!!, call.argument<Number>("odo")?.toDouble())
                        result.success(null)
                    }
                    "setServiceInterval" -> {
                        TripRecorder.setServiceInterval(
                            call.argument<String>("key")!!,
                            call.argument<Number>("km")!!.toInt(),
                            call.argument<Number>("months")!!.toInt(),
                        )
                        result.success(null)
                    }
                    "dailyList" -> result.success(TripRecorder.dailyList(call.argument<Number>("days")?.toInt() ?: 30))
                    "tripList" -> result.success(TripRecorder.tripList(call.argument<Number>("limit")?.toInt() ?: 50))
                    "accelList" -> result.success(TripRecorder.accelList())
                    "batteryHistory" -> result.success(BatteryGuard.history(call.argument<Number>("hours")?.toInt() ?: 24))
                    "healthHistory" -> result.success(HealthMonitor.history(call.argument<Number>("days")?.toInt() ?: 90))
                    "oilTopUps" -> result.success(TripRecorder.oilTopUps())
                    "addOilTopUp" -> {
                        TripRecorder.addOilTopUp(call.argument<Number>("liters")!!.toDouble())
                        result.success(null)
                    }
                    "deleteOilTopUp" -> {
                        TripRecorder.deleteOilTopUp(call.argument<Number>("ts")!!.toLong())
                        result.success(null)
                    }
                    "baselineStart" -> {
                        HealthMonitor.startBaseline()
                        result.success(null)
                    }
                    "events" -> result.success(EventLog.list())
                    "clearEvents" -> {
                        EventLog.clear()
                        result.success(null)
                    }
                    "logEvent" -> {
                        EventLog.add(call.argument<String>("tag") ?: "app", call.argument<String>("msg") ?: "")
                        result.success(null)
                    }
                    "baselineClear" -> {
                        HealthMonitor.clearBaseline()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
                // Push fresh counters (odometer, fuel left...) to the UI even without OBD traffic
                if (call.method in LOG_MUTATIONS) ObdManager.refresh()
            } catch (e: Exception) {
                result.error("log_error", e.message, null)
            }
        }

        MethodChannel(messenger, SYSTEM_CHANNEL).setMethodCallHandler { call, result ->
            val ctx = this@BaseCarActivity
            when (call.method) {
                "hasNotificationAccess" -> result.success(MediaHub.hasNotificationAccess())
                "hasOverlayPermission" -> result.success(SystemActions.hasOverlayPermission(ctx))
                "isDefaultLauncher" -> result.success(SystemActions.isDefaultLauncher(ctx))
                "isIgnoringBatteryOptimizations" -> result.success(SystemActions.isIgnoringBatteryOptimizations(ctx))
                "isDeviceAdmin" -> result.success(SystemActions.isDeviceAdmin(ctx))
                "requestDeviceAdmin" -> result.success(SystemActions.requestDeviceAdmin(ctx))
                "openNotificationAccessSettings" -> result.success(SystemActions.openNotificationAccessSettings(ctx))
                "openOverlaySettings" -> result.success(SystemActions.openOverlaySettings(ctx))
                "openHomeSettings" -> result.success(SystemActions.openHomeSettings(ctx))
                "openAppSettings" -> result.success(SystemActions.openAppSettings(ctx))
                "openDialer" -> result.success(SystemActions.openDialer(ctx))
                "launchApp" -> {
                    val pkg = call.argument<String>("package")
                    result.success(pkg != null && SystemActions.launchApp(ctx, pkg))
                }
                "installedApps" -> InstalledApps.list(ctx) { result.success(it) }
                "appIcon" -> {
                    val pkg = call.argument<String>("package")
                    val size = call.argument<Int>("size") ?: 96
                    if (pkg == null) result.success(null) else InstalledApps.icon(ctx, pkg, size) { result.success(it) }
                }
                "dockItems" -> result.success(InstalledApps.dockItems(ctx))
                "setDockItems" -> {
                    InstalledApps.setDockItems(ctx, call.argument<String>("json"))
                    result.success(null)
                }
                "isDashboard" -> result.success(isDashboard)
                "openSplit" -> {
                    val pkg = call.argument<String>("package")
                    result.success(pkg != null && SystemActions.openSplit(ctx, pkg))
                }
                "openRoute" -> {
                    val lat = call.argument<Number>("lat")?.toDouble()
                    val lon = call.argument<Number>("lon")?.toDouble()
                    result.success(
                        lat != null && lon != null && SystemActions.openRoute(ctx, lat, lon, call.argument<String>("name")),
                    )
                }
                "openSearch" -> {
                    val query = call.argument<String>("query")
                    result.success(query != null && SystemActions.openSearch(ctx, query))
                }
                "exitSplit" -> {
                    SystemActions.exitSplit(ctx)
                    result.success(null)
                }
                "startVoice" -> {
                    VoiceActivity.start(ctx)
                    result.success(null)
                }
                "radarState" -> result.success(RadarService.stateFor(ctx))
                "setRadarSetting" -> {
                    RadarSettings.set(ctx, call.argument<String>("key") ?: "", call.argument<Any>("value"))
                    result.success(null)
                }
                "wakeState" -> result.success(WakeWord.state(ctx))
                "setWakeEnabled" -> {
                    val on = call.argument<Boolean>("on") ?: false
                    if (on && !WakeWord.micGranted(ctx)) {
                        requestPermissions(arrayOf(android.Manifest.permission.RECORD_AUDIO), 42)
                    }
                    if (on) WakeWord.download(ctx)
                    WakeWord.setEnabled(ctx, on)
                    result.success(null)
                }
                "setWakePhrase" -> WakeWord.setPhrase(ctx, call.argument<String>("phrase") ?: "") { result.success(it) }
                "downloadWakeModel" -> {
                    WakeWord.download(ctx)
                    result.success(null)
                }
                "voiceFloating" -> result.success(FloatingMic.isEnabled(ctx))
                "setVoiceFloating" -> {
                    FloatingMic.setEnabled(ctx, call.argument<Boolean>("on") ?: true)
                    AppVisibility.refresh()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQUEST_BLUETOOTH) ObdManager.refresh()
        if (requestCode == 42) WakeWord.ensureRunning(this) // microphone for the wake word
    }

    /** Ignition ON -> keep screen on. OFF -> system screen timeout turns it off. */
    private fun applyScreenFlags(ignitionOn: Boolean) {
        if (ignitionOn) {
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
    }
}
