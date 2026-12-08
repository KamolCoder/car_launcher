package uz.kamol.car_launcher

import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import java.lang.ref.WeakReference

/**
 * Same Flutter UI as MainActivity, but a normal resizeable task (no HOME category),
 * so it can sit in split screen next to Yandex Navigator.
 */
class DashboardActivity : BaseCarActivity() {

    companion object {
        private const val EXTRA_ADJACENT_PACKAGE = "adjacent_package"
        private const val EXTRA_ADJACENT_INTENT = "adjacent_intent"

        /** Delay so this activity is resumed full-screen before the adjacent launch. */
        private const val ADJACENT_DELAY_MS = 400L

        private var current = WeakReference<DashboardActivity>(null)

        /** Closes the split-screen task (ignition OFF). */
        fun finishCurrent() {
            current.get()?.finishAndRemoveTask()
        }

        fun start(context: Context, adjacentPackage: String) {
            val intent = Intent(context, DashboardActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                .putExtra(EXTRA_ADJACENT_PACKAGE, adjacentPackage)
            context.startActivity(intent)
        }

        /** Same, but the adjacent side opens [adjacent] (e.g. a Navigator route). */
        fun start(context: Context, adjacent: Intent) {
            val intent = Intent(context, DashboardActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                .putExtra(EXTRA_ADJACENT_INTENT, adjacent)
            context.startActivity(intent)
        }
    }

    override val isDashboard = true

    private val handler = Handler(Looper.getMainLooper())
    private var pendingPackage: String? = null
    private var pendingIntent: Intent? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        current = WeakReference(this)
        readPending(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        readPending(intent)
    }

    @Suppress("DEPRECATION")
    private fun readPending(intent: Intent?) {
        pendingPackage = intent?.getStringExtra(EXTRA_ADJACENT_PACKAGE)
        pendingIntent = intent?.getParcelableExtra(EXTRA_ADJACENT_INTENT)
    }

    override fun onResume() {
        super.onResume()
        val pkg = pendingPackage
        val adjacent = pendingIntent
        pendingPackage = null
        pendingIntent = null
        when {
            adjacent != null -> handler.postDelayed({ SystemActions.launchAdjacent(this, adjacent) }, ADJACENT_DELAY_MS)
            pkg != null -> handler.postDelayed({ SystemActions.launchAdjacent(this, pkg) }, ADJACENT_DELAY_MS)
        }
    }

    override fun onDestroy() {
        if (current.get() === this) current = WeakReference(null)
        handler.removeCallbacksAndMessages(null)
        super.onDestroy()
    }
}
