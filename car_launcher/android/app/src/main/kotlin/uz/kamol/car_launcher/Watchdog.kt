package uz.kamol.car_launcher

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.SystemClock

/**
 * Cheap tablets kill foreground services now and then. Every ~15 min an inexact alarm checks
 * that CarModeService is alive and starts it again (logged in [EventLog]).
 */
class Watchdog : BroadcastReceiver() {

    companion object {
        private const val INTERVAL_MS = AlarmManager.INTERVAL_FIFTEEN_MINUTES

        fun schedule(context: Context) {
            val am = context.getSystemService(AlarmManager::class.java) ?: return
            val pi = PendingIntent.getBroadcast(
                context,
                0,
                Intent(context, Watchdog::class.java),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            am.setInexactRepeating(
                AlarmManager.ELAPSED_REALTIME_WAKEUP,
                SystemClock.elapsedRealtime() + INTERVAL_MS,
                INTERVAL_MS,
                pi,
            )
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (CarModeService.running) return
        EventLog.init(context)
        EventLog.add("service", "Сервис был остановлен системой — перезапущен")
        CarModeService.start(context, fromBoot = false)
    }
}
