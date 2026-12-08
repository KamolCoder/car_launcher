package uz.kamol.car_launcher

import android.app.Activity
import android.app.ActivityManager
import android.app.admin.DevicePolicyManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.util.Log

object AppPackages {
    const val YANDEX_NAVIGATOR = "ru.yandex.yandexnavi"
    const val YANDEX_MUSIC = "ru.yandex.music"
    const val YOUTUBE = "com.google.android.youtube"
}

object SystemActions {
    private const val TAG = "SystemActions"

    /** Requires "Display over other apps" when called from background (Android 10+). */
    fun bringLauncherToFront(context: Context) {
        val intent = Intent(context, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
        safeStart(context, intent)
    }

    fun launchApp(context: Context, packageName: String): Boolean {
        val intent = context.packageManager.getLaunchIntentForPackage(packageName) ?: return false
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return safeStart(context, intent)
    }

    /**
     * Opens an app on a voice command once the voice prompt has finished. Started from the application
     * context (allowed in background thanks to "Display over other apps" + the foreground CarModeService),
     * and started again if the launcher still ended up on top (Samsung returns to home when a task closes).
     */
    fun launchFromVoice(context: Context, packageName: String) {
        val app = context.applicationContext
        val handler = Handler(Looper.getMainLooper())
        handler.postDelayed({
            val intent = app.packageManager.getLaunchIntentForPackage(packageName) ?: return@postDelayed
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED)
            safeStart(app, intent)
        }, 150)
        handler.postDelayed({
            if (AppVisibility.launcherVisible) {
                Log.i(TAG, "Launcher came back over $packageName, starting it again")
                launchApp(app, packageName)
            }
        }, 1300)
    }

    /**
     * Split screen: [packageName] on one side, DashboardActivity on the other.
     * The home task can't be split, so the dashboard (a normal task) is started first
     * and it launches the app with FLAG_ACTIVITY_LAUNCH_ADJACENT once resumed.
     */
    fun openSplit(activity: Activity, packageName: String): Boolean {
        if (activity.packageManager.getLaunchIntentForPackage(packageName) == null) return false
        return if (activity is DashboardActivity) {
            launchAdjacent(activity, packageName)
        } else {
            try {
                DashboardActivity.start(activity, packageName)
                true
            } catch (e: Exception) {
                Log.w(TAG, "Cannot start dashboard", e)
                false
            }
        }
    }

    /** Opens the app next to [activity]; existing task (e.g. active route) is reused. */
    fun launchAdjacent(activity: Activity, packageName: String): Boolean {
        val intent = activity.packageManager.getLaunchIntentForPackage(packageName) ?: return false
        return launchAdjacent(activity, intent)
    }

    fun launchAdjacent(activity: Activity, intent: Intent): Boolean {
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_LAUNCH_ADJACENT)
        return safeStart(activity, intent)
    }

    /**
     * Route to a point in Yandex Navigator (yandexnavi://build_route_on_map), or any map app via geo: when
     * Navigator is missing. Null when nothing can handle it.
     */
    fun routeIntent(context: Context, lat: Double, lon: Double, name: String?): Intent? {
        val pm = context.packageManager
        val navi = Intent(Intent.ACTION_VIEW, Uri.parse("yandexnavi://build_route_on_map?lat_to=$lat&lon_to=$lon"))
            .setPackage(AppPackages.YANDEX_NAVIGATOR)
        if (navi.resolveActivity(pm) != null) return navi
        val label = Uri.encode(name ?: "")
        val geo = Intent(Intent.ACTION_VIEW, Uri.parse("geo:$lat,$lon?q=$lat,$lon($label)"))
        return if (geo.resolveActivity(pm) != null) geo else null
    }

    /**
     * Search on the map in Yandex Navigator (yandexnavi://map_search: list of places with road distances),
     * or any map app via geo:0,0?q= when Navigator is missing. Null when nothing can handle it.
     */
    fun searchIntent(context: Context, query: String): Intent? {
        val pm = context.packageManager
        val text = Uri.encode(query)
        val navi = Intent(Intent.ACTION_VIEW, Uri.parse("yandexnavi://map_search?text=$text"))
            .setPackage(AppPackages.YANDEX_NAVIGATOR)
        if (navi.resolveActivity(pm) != null) return navi
        val geo = Intent(Intent.ACTION_VIEW, Uri.parse("geo:0,0?q=$text"))
        return if (geo.resolveActivity(pm) != null) geo else null
    }

    /** Builds the route in split screen next to the dashboard, like the dock's Navigator button. */
    fun openRoute(activity: Activity, lat: Double, lon: Double, name: String?): Boolean {
        val intent = routeIntent(activity, lat, lon, name) ?: return false
        return openNextToDashboard(activity, intent)
    }

    /** Map search ("мечеть") in split screen next to the dashboard. */
    fun openSearch(activity: Activity, query: String): Boolean {
        val intent = searchIntent(activity, query) ?: return false
        return openNextToDashboard(activity, intent)
    }

    private fun openNextToDashboard(activity: Activity, intent: Intent): Boolean =
        if (activity is DashboardActivity) {
            launchAdjacent(activity, intent)
        } else {
            try {
                DashboardActivity.start(activity, intent)
                true
            } catch (e: Exception) {
                Log.w(TAG, "Cannot start dashboard", e)
                false
            }
        }

    /** Back to the full-screen home launcher; the other app stays in recents. */
    fun exitSplit(activity: Activity) {
        bringLauncherToFront(activity)
        if (activity is DashboardActivity) activity.finishAndRemoveTask()
    }

    // ---------------------------------------------------------------- ignition OFF cleanup

    /** Apps we close on ignition OFF (navigation, media). */
    private val APPS_TO_CLOSE = listOf(
        AppPackages.YANDEX_NAVIGATOR,
        AppPackages.YANDEX_MUSIC,
        AppPackages.YOUTUBE,
    )

    /**
     * Without root an app can't remove other apps from recents. What we can do:
     * close our split-screen task, bring the launcher to front (other apps go to background),
     * then kill their background processes. A process with an active foreground service
     * (e.g. Navigator with a running route) may survive.
     */
    fun closeAppsToHome(context: Context) {
        DashboardActivity.finishCurrent()
        bringLauncherToFront(context)
    }

    fun killBackgroundApps(context: Context) {
        val am = context.getSystemService(ActivityManager::class.java)
        for (pkg in APPS_TO_CLOSE) {
            try {
                am.killBackgroundProcesses(pkg)
            } catch (e: Exception) {
                Log.w(TAG, "Cannot kill $pkg", e)
            }
        }
    }

    private fun adminComponent(context: Context) = ComponentName(context, CarDeviceAdmin::class.java)

    fun isDeviceAdmin(context: Context): Boolean =
        context.getSystemService(DevicePolicyManager::class.java).isAdminActive(adminComponent(context))

    /** Turns the screen off right away (needs device admin; otherwise the system timeout does it). */
    fun lockScreen(context: Context): Boolean {
        if (!isDeviceAdmin(context)) return false
        return try {
            context.getSystemService(DevicePolicyManager::class.java).lockNow()
            true
        } catch (e: SecurityException) {
            Log.w(TAG, "lockNow failed", e)
            false
        }
    }

    fun requestDeviceAdmin(context: Context) = safeStart(
        context,
        Intent(DevicePolicyManager.ACTION_ADD_DEVICE_ADMIN)
            .putExtra(DevicePolicyManager.EXTRA_DEVICE_ADMIN, adminComponent(context))
            .putExtra(
                DevicePolicyManager.EXTRA_ADD_EXPLANATION,
                "Нужно только чтобы гасить экран при выключении зажигания",
            ),
    )

    fun openDialer(context: Context): Boolean =
        safeStart(context, Intent(Intent.ACTION_DIAL).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))

    fun hasOverlayPermission(context: Context): Boolean = Settings.canDrawOverlays(context)

    fun isDefaultLauncher(context: Context): Boolean {
        val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
        val info = context.packageManager.resolveActivity(intent, PackageManager.MATCH_DEFAULT_ONLY)
        return info?.activityInfo?.packageName == context.packageName
    }

    fun isIgnoringBatteryOptimizations(context: Context): Boolean {
        val pm = context.getSystemService(Context.POWER_SERVICE) as PowerManager
        return pm.isIgnoringBatteryOptimizations(context.packageName)
    }

    fun openNotificationAccessSettings(context: Context) =
        safeStart(context, Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))

    fun openOverlaySettings(context: Context) = safeStart(
        context,
        Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:${context.packageName}")),
    )

    fun openHomeSettings(context: Context) = safeStart(context, Intent(Settings.ACTION_HOME_SETTINGS))

    fun openAppSettings(context: Context) = safeStart(
        context,
        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${context.packageName}")),
    )

    private fun safeStart(context: Context, intent: Intent): Boolean = try {
        if (context !is Activity) intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        context.startActivity(intent)
        true
    } catch (e: Exception) {
        Log.w(TAG, "Cannot start $intent", e)
        false
    }
}
