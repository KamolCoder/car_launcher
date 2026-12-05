package uz.kamol.car_launcher

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PixelFormat
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import kotlin.math.abs

/**
 * Draggable round mic button over other apps (YouTube, Navigator...).
 * Shown while ignition is ON, the launcher is not on screen and the setting is on. Tap = VoiceActivity.
 * Owned by CarModeService; all calls on the main thread.
 */
class FloatingMic(private val context: Context) {

    companion object {
        private const val PREFS = "voice"
        /** New key: the button is now off by default (old "floating" = true is ignored). */
        const val KEY_ENABLED = "floating_v2"

        fun isEnabled(context: Context) =
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean(KEY_ENABLED, false)

        fun setEnabled(context: Context, on: Boolean) {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putBoolean(KEY_ENABLED, on).apply()
        }
    }

    private val handler = Handler(Looper.getMainLooper())
    private val wm = context.getSystemService(WindowManager::class.java)
    private val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    private var view: View? = null
    private val size = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, 72f, context.resources.displayMetrics).toInt()

    private val visibilityListener: () -> Unit = { handler.post { update() } }
    private val ignitionListener: (Boolean) -> Unit = { handler.post { update() } }

    fun start() {
        AppVisibility.addListener(visibilityListener)
        CarState.addListener(ignitionListener)
        update()
    }

    fun stop() {
        AppVisibility.removeListener(visibilityListener)
        CarState.removeListener(ignitionListener)
        hide()
    }

    fun update() {
        val show = CarState.ignitionOn &&
            !AppVisibility.launcherVisible &&
            !AppVisibility.voiceActive &&
            isEnabled(context) &&
            Settings.canDrawOverlays(context)
        if (show) show() else hide()
    }

    @SuppressLint("ClickableViewAccessibility")
    private fun show() {
        if (view != null) return
        val params = WindowManager.LayoutParams(
            size,
            size,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            val dm = context.resources.displayMetrics
            x = prefs.getInt("x", dm.widthPixels - size - size / 4)
            y = prefs.getInt("y", dm.heightPixels / 2 - size / 2)
        }
        val v = ButtonView(context)
        var downX = 0f
        var downY = 0f
        var startX = 0
        var startY = 0
        var moved = false
        v.setOnTouchListener { _, e ->
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downX = e.rawX
                    downY = e.rawY
                    startX = params.x
                    startY = params.y
                    moved = false
                    v.down = true
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = e.rawX - downX
                    val dy = e.rawY - downY
                    if (abs(dx) + abs(dy) > size / 6) moved = true
                    if (moved) {
                        params.x = startX + dx.toInt()
                        params.y = startY + dy.toInt()
                        try {
                            wm.updateViewLayout(v, params)
                        } catch (ex: Exception) {
                            // view already removed
                        }
                    }
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    v.down = false
                    if (moved) {
                        prefs.edit().putInt("x", params.x).putInt("y", params.y).apply()
                    } else if (e.actionMasked == MotionEvent.ACTION_UP) {
                        VoiceActivity.start(context)
                    }
                }
            }
            true
        }
        try {
            wm.addView(v, params)
            view = v
        } catch (e: Exception) {
            android.util.Log.w("FloatingMic", "Cannot add overlay", e)
        }
    }

    private fun hide() {
        val v = view ?: return
        view = null
        try {
            wm.removeView(v)
        } catch (e: Exception) {
            // ignore
        }
    }

    private class ButtonView(context: Context) : View(context) {
        private val paint = Paint(Paint.ANTI_ALIAS_FLAG)

        var down = false
            set(value) {
                field = value
                invalidate()
            }

        override fun onDraw(canvas: Canvas) {
            val cx = width / 2f
            val cy = height / 2f
            val r = minOf(width, height) / 2f
            paint.style = Paint.Style.FILL
            paint.color = Color.argb(if (down) 255 else 215, 14, 20, 32)
            canvas.drawCircle(cx, cy, r * 0.96f, paint)
            paint.style = Paint.Style.STROKE
            paint.strokeWidth = r * 0.07f
            paint.color = Color.rgb(79, 195, 247)
            canvas.drawCircle(cx, cy, r * 0.88f, paint)
            drawMic(canvas, cx, cy, r * 0.9f, Color.rgb(79, 195, 247), paint)
        }
    }
}
