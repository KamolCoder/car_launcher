package uz.kamol.car_launcher

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.util.Log
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import java.util.Locale

/**
 * Translucent voice prompt over any app (own task, so YouTube / Navigator stay underneath):
 * listen (Android SpeechRecognizer, ru-RU, offline preferred) -> VoiceCommands -> speak the reply -> finish.
 */
class VoiceActivity : Activity() {

    companion object {
        private const val TAG = "VoiceActivity"
        private const val REQUEST_MIC = 41

        // SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED / ERROR_LANGUAGE_UNAVAILABLE (API 31+).
        private const val ERROR_LANGUAGE_NOT_SUPPORTED = 12
        private const val ERROR_LANGUAGE_UNAVAILABLE = 13

        /** The offline Russian pack is missing: skip the offline attempt for the rest of the process. */
        @Volatile
        private var offlineUnavailable = false

        fun start(context: Context) {
            val intent = Intent(context, VoiceActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_ANIMATION)
            try {
                context.startActivity(intent)
            } catch (e: Exception) {
                Log.w(TAG, "Cannot start voice", e)
            }
        }
    }

    private val handler = Handler(Looper.getMainLooper())
    private var recognizer: SpeechRecognizer? = null
    private var downloader: SpeechRecognizer? = null
    private var tts: TextToSpeech? = null
    private var ttsReady = false
    private var pendingReply: String? = null
    private var done = false

    private lateinit var status: TextView
    private lateinit var heard: TextView
    private lateinit var mic: MicView

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        AppVisibility.setVoiceActive(true)
        buildUi()
        tts = TextToSpeech(applicationContext) { code ->
            if (code == TextToSpeech.SUCCESS) {
                tts?.setLanguage(Locale("ru", "RU"))
                ttsReady = true
                pendingReply?.let { speakAndFinish(it) }
            } else if (pendingReply != null) {
                finishSoon(1500)
            }
        }
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
            listen()
        } else {
            requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), REQUEST_MIC)
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != REQUEST_MIC) return
        if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
            listen()
        } else {
            showMessage("Нет доступа к микрофону")
            finishSoon(2000)
        }
    }

    override fun onDestroy() {
        handler.removeCallbacksAndMessages(null)
        recognizer?.destroy()
        recognizer = null
        downloader?.destroy()
        downloader = null
        tts?.stop()
        tts?.shutdown()
        tts = null
        AppVisibility.setVoiceActive(false)
        super.onDestroy()
    }

    // ---------------------------------------------------------------- recognition

    private fun listen(preferOffline: Boolean = !offlineUnavailable) {
        if (!SpeechRecognizer.isRecognitionAvailable(this)) {
            showMessage("Распознавание речи недоступно. Установите приложение Google")
            finishSoon(3000)
            return
        }
        val r = SpeechRecognizer.createSpeechRecognizer(this)
        recognizer = r
        r.setRecognitionListener(object : RecognitionListener {
            override fun onReadyForSpeech(params: Bundle?) {
                status.text = "Говорите…"
            }

            override fun onBeginningOfSpeech() {}

            override fun onRmsChanged(rmsdB: Float) {
                mic.level = ((rmsdB + 2f) / 12f).coerceIn(0f, 1f)
            }

            override fun onBufferReceived(buffer: ByteArray?) {}

            override fun onEndOfSpeech() {
                status.text = "Обрабатываю…"
                mic.level = 0f
            }

            override fun onError(error: Int) {
                if (done) return
                val languageMissing = error == ERROR_LANGUAGE_UNAVAILABLE || error == ERROR_LANGUAGE_NOT_SUPPORTED
                if (languageMissing && preferOffline) {
                    // No offline Russian pack: start its download and retry right away with online recognition.
                    Log.i(TAG, "Offline ru-RU unavailable ($error), retrying online")
                    offlineUnavailable = true
                    requestOfflineDownload()
                    status.text = "Подключаюсь…"
                    handler.post {
                        r.destroy()
                        if (recognizer === r) recognizer = null
                        if (!done && !isFinishing) listen(preferOffline = false)
                    }
                    return
                }
                val text = when (error) {
                    SpeechRecognizer.ERROR_NO_MATCH, SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "Не расслышал"
                    SpeechRecognizer.ERROR_NETWORK, SpeechRecognizer.ERROR_NETWORK_TIMEOUT, 11 ->
                        if (offlineUnavailable) "Нет интернета, а русский офлайн-пакет не скачан" else "Нет интернета"
                    SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "Нет доступа к микрофону"
                    SpeechRecognizer.ERROR_AUDIO -> "Микрофон занят другим приложением"
                    SpeechRecognizer.ERROR_RECOGNIZER_BUSY, 10 -> "Распознавание занято, попробуйте ещё раз"
                    ERROR_LANGUAGE_UNAVAILABLE, ERROR_LANGUAGE_NOT_SUPPORTED ->
                        "Русский язык недоступен. Обновите приложение Google и скачайте русский для голосового ввода"
                    else -> "Ошибка распознавания ($error)"
                }
                showMessage(text)
                finishSoon(1800)
            }

            override fun onResults(results: Bundle?) {
                val list = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION).orEmpty()
                onPhrase(list)
            }

            override fun onPartialResults(partialResults: Bundle?) {
                partialResults?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()
                    ?.takeIf { it.isNotBlank() }?.let { heard.text = it }
            }

            override fun onEvent(eventType: Int, params: Bundle?) {}
        })
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE, "ru-RU")
            .putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            .putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 5)
            .putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, preferOffline)
            .putExtra(RecognizerIntent.EXTRA_CALLING_PACKAGE, packageName)
        status.text = "Слушаю…"
        r.startListening(intent)
    }

    /** Android 13+: ask the on-device recognizer to download the Russian model in the background (once per process). */
    private fun requestOfflineDownload() {
        if (android.os.Build.VERSION.SDK_INT < 33 || downloader != null) return
        try {
            if (!SpeechRecognizer.isOnDeviceRecognitionAvailable(this)) return
            val d = SpeechRecognizer.createOnDeviceSpeechRecognizer(this)
            downloader = d
            d.triggerModelDownload(
                Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
                    .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                    .putExtra(RecognizerIntent.EXTRA_LANGUAGE, "ru-RU"),
            )
        } catch (e: Throwable) {
            Log.w(TAG, "Offline model download not available", e)
        }
    }

    private fun onPhrase(candidates: List<String>) {
        if (done) return
        done = true
        if (candidates.isEmpty()) {
            showMessage("Не расслышал")
            finishSoon(1500)
            return
        }
        heard.text = candidates.first()
        val result = try {
            VoiceCommands.handle(this, candidates)
        } catch (e: Exception) {
            Log.w(TAG, "Command failed", e)
            VoiceCommands.Result("Не получилось выполнить команду")
        }
        result.launch?.let { pkg ->
            // Close the prompt first, then open the app: otherwise closing our task can bring the launcher back.
            status.text = "Открываю…"
            mic.ok = true
            SystemActions.launchFromVoice(this, pkg)
            finishAndRemoveTask()
            overridePendingTransition(0, 0)
            return
        }
        val reply = result.reply
        if (reply == null) {
            status.text = "Готово"
            mic.ok = true
            finishSoon(500)
            return
        }
        status.text = reply
        if (!result.understood) mic.error = true
        if (ttsReady) speakAndFinish(reply) else pendingReply = reply
    }

    private fun speakAndFinish(text: String) {
        pendingReply = null
        val t = tts ?: return finishSoon(1500)
        t.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
            override fun onStart(utteranceId: String?) {}
            override fun onDone(utteranceId: String?) = finishSoon(300)

            @Deprecated("Deprecated in Java")
            override fun onError(utteranceId: String?) = finishSoon(1500)
        })
        t.speak(text, TextToSpeech.QUEUE_FLUSH, null, "reply")
        finishSoon(12_000) // safety net
    }

    private fun showMessage(text: String) {
        status.text = text
        mic.error = true
        mic.level = 0f
    }

    private fun finishSoon(delayMs: Long) {
        handler.postDelayed({ if (!isFinishing) finish() }, delayMs)
    }

    // ---------------------------------------------------------------- UI (no layout resources)

    private fun dp(v: Float) = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, resources.displayMetrics)

    private fun buildUi() {
        val root = FrameLayout(this).apply {
            setBackgroundColor(Color.argb(90, 0, 0, 0))
            setOnClickListener { finish() } // tap outside = cancel
        }
        val card = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            val pad = dp(24f).toInt()
            setPadding(pad, pad, pad * 2, pad)
            background = GradientDrawable().apply {
                cornerRadius = dp(36f)
                setColor(Color.argb(240, 14, 20, 32))
                setStroke(dp(1f).toInt(), Color.argb(60, 255, 255, 255))
            }
            elevation = dp(16f)
            isClickable = true // don't cancel when tapping the card
        }
        mic = MicView(this)
        card.addView(mic, LinearLayout.LayoutParams(dp(88f).toInt(), dp(88f).toInt()))
        val texts = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(24f).toInt(), 0, 0, 0)
        }
        status = TextView(this).apply {
            setTextColor(Color.rgb(242, 244, 248))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 26f)
            text = "Слушаю…"
        }
        heard = TextView(this).apply {
            setTextColor(Color.rgb(139, 147, 161))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 20f)
            text = "Например: «следующий трек», «включи ютуб», «сколько до ТО»"
        }
        texts.addView(status)
        texts.addView(heard)
        card.addView(texts, LinearLayout.LayoutParams(dp(560f).toInt(), LinearLayout.LayoutParams.WRAP_CONTENT))
        root.addView(
            card,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.WRAP_CONTENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL,
            ).apply { bottomMargin = dp(48f).toInt() },
        )
        setContentView(root)
    }
}

/** Round mic glyph with a ring that grows with the voice level. */
class MicView(context: Context) : View(context) {
    private val accent = Color.rgb(79, 195, 247)
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private var shown = 0f

    var level = 0f
        set(v) {
            field = v
            invalidate()
        }
    var ok = false
        set(v) {
            field = v
            invalidate()
        }
    var error = false
        set(v) {
            field = v
            invalidate()
        }

    override fun onDraw(canvas: Canvas) {
        val cx = width / 2f
        val cy = height / 2f
        val r = minOf(width, height) / 2f
        shown += (level - shown) * 0.35f
        val color = when {
            error -> Color.rgb(255, 176, 32)
            ok -> Color.rgb(52, 199, 89)
            else -> accent
        }
        paint.style = Paint.Style.FILL
        paint.color = color
        paint.alpha = (60 + 120 * shown).toInt()
        canvas.drawCircle(cx, cy, r * (0.72f + 0.28f * shown), paint)
        paint.alpha = 255
        canvas.drawCircle(cx, cy, r * 0.62f, paint)
        drawMic(canvas, cx, cy, r * 0.62f, Color.rgb(10, 14, 22), paint)
        if (shown > 0.01f) postInvalidateOnAnimation()
    }
}

/** Simple microphone glyph centered at (cx, cy) inside radius [r]. */
fun drawMic(canvas: Canvas, cx: Float, cy: Float, r: Float, color: Int, paint: Paint) {
    paint.color = color
    paint.style = Paint.Style.FILL
    val w = r * 0.36f
    val h = r * 0.62f
    canvas.drawRoundRect(RectF(cx - w / 2, cy - h * 0.75f, cx + w / 2, cy + h * 0.25f), w / 2, w / 2, paint)
    paint.style = Paint.Style.STROKE
    paint.strokeWidth = r * 0.09f
    paint.strokeCap = Paint.Cap.ROUND
    val arc = RectF(cx - w, cy - h * 0.45f, cx + w, cy + h * 0.45f)
    canvas.drawArc(arc, 20f, 140f, false, paint)
    canvas.drawLine(cx, cy + h * 0.45f, cx, cy + h * 0.68f, paint)
    canvas.drawLine(cx - w * 0.6f, cy + h * 0.68f, cx + w * 0.6f, cy + h * 0.68f, paint)
    paint.style = Paint.Style.FILL
}
