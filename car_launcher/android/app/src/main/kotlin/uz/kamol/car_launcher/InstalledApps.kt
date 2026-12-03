package uz.kamol.car_launcher

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Handler
import android.os.Looper
import java.io.ByteArrayOutputStream
import kotlin.concurrent.thread

/** Launchable apps for the dock editor, their icons, and the stored dock layout. */
object InstalledApps {
    private const val PREFS = "dock"
    private const val KEY_ITEMS = "items"
    private val main = Handler(Looper.getMainLooper())

    /** Apps with a launcher icon, sorted by name; this launcher itself is excluded. */
    fun list(context: Context, done: (List<Map<String, String>>) -> Unit) {
        val app = context.applicationContext
        thread(name = "apps-list") {
            val pm = app.packageManager
            val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
            val apps = pm.queryIntentActivities(intent, 0)
                .map { it.activityInfo.packageName to it.loadLabel(pm).toString() }
                .filter { it.first != app.packageName }
                .distinctBy { it.first }
                .sortedBy { it.second.lowercase() }
                .map { mapOf("package" to it.first, "label" to it.second) }
            main.post { done(apps) }
        }
    }

    /** App icon as PNG ([sizePx] square), null if the app is gone. */
    fun icon(context: Context, packageName: String, sizePx: Int, done: (ByteArray?) -> Unit) {
        val app = context.applicationContext
        thread(name = "apps-icon") {
            val bytes = try {
                val drawable = app.packageManager.getApplicationIcon(packageName)
                val size = sizePx.coerceIn(24, 256)
                val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
                drawable.setBounds(0, 0, size, size)
                drawable.draw(Canvas(bitmap))
                ByteArrayOutputStream().use { out ->
                    bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)
                    bitmap.recycle()
                    out.toByteArray()
                }
            } catch (e: Exception) {
                null
            }
            main.post { done(bytes) }
        }
    }

    /** Dock items as stored by Flutter (JSON array of ids); null = never customized. */
    fun dockItems(context: Context): String? =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY_ITEMS, null)

    fun setDockItems(context: Context, json: String?) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().apply {
            if (json == null) remove(KEY_ITEMS) else putString(KEY_ITEMS, json)
        }.apply()
    }
}
