package uz.kamol.car_launcher

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.ToneGenerator
import android.provider.Settings
import android.speech.tts.TextToSpeech
import android.util.Log
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import java.util.Locale
import kotlin.math.roundToInt

/**
 * Presents BatteryGuard alerts. Main thread only.
 *  - Banner over any app (display-over-other-apps permission), with «Выключить музыку» / «Скрыть».
 *  - Heads-up notification with the same actions (works without the overlay permission and on the lock screen).
 *  - Voice (TextToSpeech, ducks the music) or, if the voice is off / unavailable, a short beep.
 */
class BatteryAlerter(private val context: Context) {

    class Info(val critical: Boolean, val voltage: Double, val percent: Int?, val minutesLeft: Double?)

    companion object {
        private const val TAG = "BatteryAlerter"
        private const val CHANNEL_ID = "battery_guard"
        private const val NOTIFICATION_ID = 1201
        const val ACTION_PAUSE = "uz.kamol.car_launcher.BATTERY_PAUSE_MUSIC"
        const val ACTION_SNOOZE = "uz.kamol.car_launcher.BATTERY_SNOOZE"

        private val WARNING_COLOR = Color.rgb(0xFF, 0xB0, 0x20)
        private val CRITICAL_COLOR = Color.rgb(0xFF, 0x45, 0x3A)

        /** "1 ч 20 мин" / "35 мин" / null. */
        fun formatMinutes(min: Double?): String? {
            min ?: return null
            val m = min.roundToInt()
            if (m < 1) return "меньше минуты"
            return if (m >= 60) "${m / 60} ч ${m % 60} мин" else "$m мин"
        }
    }

    private val wm = context.getSystemService(WindowManager::class.java)
    private val nm = context.getSystemService(NotificationManager::class.java)
    private var view: LinearLayout? = null
    private var title: TextView? = null
    private var subtitle: TextView? = null
    private var pauseButton: Button? = null

    private var tts: TextToSpeech? = null
    private var ttsReady = false
    private var pendingSpeech: String? = null

    init {
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL_ID, "Аккумулятор на стоянке", NotificationManager.IMPORTANCE_HIGH).apply {
                description = "Предупреждение о разряде АКБ при заглушённом двигателе"
                setSound(null, null) // the voice / beep comes from BatteryAlerter itself
            },
        )
    }

    private fun dp(v: Float) = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, context.resources.displayMetrics)

    /** New alert (level raised or a reminder): banner + notification + voice. */
    fun show(info: Info, playing: Boolean, speak: Boolean, autoPaused: Boolean) {
        EventLog.add("battery", titleText(info) + if (autoPaused) " · музыка выключена" else "")
        showBanner(info, playing, autoPaused)
        notify(info, playing, autoPaused)
        val phrase = phrase(info, playing, autoPaused)
        if (speak) say(phrase) else beep(info.critical)
    }

    /** Fresh numbers on an alert that is already on screen; nothing if it was hidden. */
    fun update(info: Info, playing: Boolean) {
        if (view == null) return
        showBanner(info, playing, autoPaused = false)
        notify(info, playing, autoPaused = false)
    }

    fun hide() {
        removeBanner()
        nm.cancel(NOTIFICATION_ID)
    }

    // ---------------------------------------------------------------- texts

    private fun titleText(info: Info): String {
        val pct = info.percent?.let { " · ≈$it %" } ?: ""
        val v = String.format(Locale.US, "%.2f", info.voltage).replace('.', ',')
        return if (info.critical) "АКБ почти разряжен: $v В$pct" else "АКБ разряжается: $v В$pct"
    }

    private fun subtitleText(info: Info, playing: Boolean, autoPaused: Boolean): String {
        val left = formatMinutes(info.minutesLeft)
        return when {
            autoPaused -> "Музыка выключена, чтобы машина завелась. Заведите двигатель"
            info.critical -> "Машина может не завестись. " + if (playing) "Выключите музыку или заведите двигатель" else "Заведите двигатель"
            left != null -> "До критического уровня ≈ $left. Заведите двигатель или выключите музыку"
            else -> "Двигатель заглушён. Заведите двигатель или выключите музыку"
        }
    }

    private fun phrase(info: Info, playing: Boolean, autoPaused: Boolean): String = when {
        autoPaused -> "Аккумулятор почти разряжен. Музыка выключена. Заведите двигатель."
        info.critical -> "Внимание! Аккумулятор почти разряжен. " +
            if (playing) "Выключите музыку или заведите двигатель." else "Заведите двигатель."
        else -> "Аккумулятор разряжается." +
            (formatMinutes(info.minutesLeft)?.let { " Осталось примерно $it." } ?: "")
    }

    // ---------------------------------------------------------------- banner

    private fun showBanner(info: Info, playing: Boolean, autoPaused: Boolean) {
        if (!Settings.canDrawOverlays(context)) return
        if (view == null) addBanner()
        val accent = if (info.critical) CRITICAL_COLOR else WARNING_COLOR
        title?.text = "🔋  ${titleText(info)}"
        title?.setTextColor(accent)
        subtitle?.text = subtitleText(info, playing, autoPaused)
        pauseButton?.visibility = if (playing) View.VISIBLE else View.GONE
        (view?.background as? GradientDrawable)?.setStroke(dp(2f).toInt(), accent)
    }

    private fun addBanner() {
        val box = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(20f).toInt(), dp(12f).toInt(), dp(20f).toInt(), dp(12f).toInt())
            background = GradientDrawable().apply {
                cornerRadius = dp(18f)
                setColor(Color.argb(240, 16, 20, 30))
            }
        }
        title = TextView(context).apply {
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 22f)
            paint.isFakeBoldText = true
        }
        subtitle = TextView(context).apply {
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 16f)
            setTextColor(Color.argb(220, 255, 255, 255))
            maxWidth = dp(620f).toInt()
        }
        val buttons = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.END
            setPadding(0, dp(8f).toInt(), 0, 0)
        }
        pauseButton = Button(context).apply {
            text = "Выключить музыку"
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 16f)
            setOnClickListener { BatteryGuard.pauseMusic() }
        }
        val hideButton = Button(context).apply {
            text = "Скрыть"
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 16f)
            setOnClickListener { BatteryGuard.snooze() }
        }
        buttons.addView(pauseButton)
        buttons.addView(hideButton)
        box.addView(title)
        box.addView(subtitle)
        box.addView(buttons)
        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            // Touchable (buttons) but never takes focus / the keyboard from the app below
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
            y = dp(16f).toInt()
        }
        try {
            wm.addView(box, params)
            view = box
        } catch (e: Exception) {
            Log.w(TAG, "Cannot add overlay", e)
            view = null
        }
    }

    private fun removeBanner() {
        view?.let {
            try {
                wm.removeView(it)
            } catch (e: Exception) {
                Log.w(TAG, "removeView failed", e)
            }
        }
        view = null
        title = null
        subtitle = null
        pauseButton = null
    }

    // ---------------------------------------------------------------- notification

    private fun notify(info: Info, playing: Boolean, autoPaused: Boolean) {
        val open = PendingIntent.getActivity(
            context, 0, Intent(context, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = Notification.Builder(context, CHANNEL_ID)
            .setContentTitle(titleText(info))
            .setContentText(subtitleText(info, playing, autoPaused))
            .setStyle(Notification.BigTextStyle().bigText(subtitleText(info, playing, autoPaused)))
            .setSmallIcon(android.R.drawable.ic_dialog_alert)
            .setCategory(Notification.CATEGORY_ALARM)
            .setColor(if (info.critical) CRITICAL_COLOR else WARNING_COLOR)
            .setOnlyAlertOnce(true)
            .setContentIntent(open)
        if (playing) builder.addAction(action(ACTION_PAUSE, "Выключить музыку", 1))
        builder.addAction(action(ACTION_SNOOZE, "Скрыть", 2))
        try {
            nm.notify(NOTIFICATION_ID, builder.build())
        } catch (e: SecurityException) {
            Log.w(TAG, "No notification permission", e) // Android 13+: POST_NOTIFICATIONS not granted
        }
    }

    private fun action(name: String, label: String, code: Int): Notification.Action {
        val intent = Intent(context, CarModeService::class.java).setAction(name)
        val pi = PendingIntent.getService(context, code, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        return Notification.Action.Builder(null, label, pi).build()
    }

    // ---------------------------------------------------------------- sound

    private fun say(text: String) {
        val t = tts
        if (t == null) {
            pendingSpeech = text
            tts = TextToSpeech(context) { code ->
                ttsReady = code == TextToSpeech.SUCCESS
                if (ttsReady) {
                    tts?.language = Locale("ru", "RU")
                    tts?.setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                            .build(),
                    )
                }
                val pending = pendingSpeech
                pendingSpeech = null
                if (pending != null) {
                    if (ttsReady) speakNow(pending) else beep(true)
                }
            }
            return
        }
        if (ttsReady) speakNow(text) else beep(true)
    }

    private fun speakNow(text: String) {
        tts?.speak(text, TextToSpeech.QUEUE_FLUSH, null, "battery")
    }

    private fun beep(critical: Boolean) {
        try {
            val tg = ToneGenerator(AudioManager.STREAM_NOTIFICATION, 90)
            tg.startTone(if (critical) ToneGenerator.TONE_CDMA_ALERT_CALL_GUARD else ToneGenerator.TONE_PROP_BEEP2, 1200)
            android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({ tg.release() }, 1500)
        } catch (e: Exception) {
            Log.w(TAG, "beep failed", e)
        }
    }
}
