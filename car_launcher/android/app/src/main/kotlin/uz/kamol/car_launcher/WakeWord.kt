package uz.kamol.car_launcher

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import org.vosk.LibVosk
import org.vosk.LogLevel
import org.vosk.Model
import org.vosk.Recognizer
import org.vosk.android.RecognitionListener
import org.vosk.android.SpeechService
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.util.zip.ZipInputStream
import kotlin.concurrent.thread

/**
 * Wake phrase (default «Привет, машина», user-defined in Settings) → VoiceActivity, fully offline (Vosk, small Russian model ~45 MB,
 * downloaded once from alphacephei.com). The recognizer runs with a tiny grammar, so it only
 * decides between the wake phrases and "[unk]" — cheap enough to listen all the time.
 */
object WakeWord {
    private const val TAG = "WakeWord"
    private const val DEFAULT_PHRASE = "привет машина"
    private const val KEY_PHRASE = "wake_phrase"

    private const val MODEL_URL = "https://alphacephei.com/vosk/models/vosk-model-small-ru-0.22.zip"
    private const val PREFS = "voice"
    private const val KEY_ENABLED = "wake"

    @Volatile var downloading = false
        private set
    @Volatile var progress = 0
        private set
    @Volatile var error: String? = null
        private set
    @Volatile var listening = false
        internal set

    /** Set by the running service: the phrase changed, restart the recognizer with the new grammar. */
    @Volatile var onPhraseChanged: (() -> Unit)? = null

    /** Lower case, ё → е, letters/digits only, single spaces: "Эй, Спарк!" → "эй спарк". */
    fun normalize(text: String): String =
        text.lowercase(java.util.Locale("ru")).replace('ё', 'е')
            .replace(Regex("[^\\p{L}\\p{Nd}]+"), " ").trim()

    fun phrase(context: Context): String =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY_PHRASE, null) ?: DEFAULT_PHRASE

    /** The default phrase also accepts «слушай, машина». */
    private fun phrases(context: Context): List<String> {
        val p = phrase(context)
        return if (p == DEFAULT_PHRASE) listOf(DEFAULT_PHRASE, "слушай машина") else listOf(p)
    }

    fun grammar(context: Context): String = JSONArray(phrases(context) + "[unk]").toString()

    fun matches(context: Context, text: String) = phrases(context).any { text.contains(it) }

    /** "эй спарк" → "Эй, спарк" for the UI. */
    fun label(context: Context): String {
        val words = phrase(context).split(' ')
        val text = if (words.size == 2) "${words[0]}, ${words[1]}" else words.joinToString(" ")
        return text.replaceFirstChar { it.titlecase() }
    }

    /**
     * Checks the words against the model vocabulary and saves the phrase if all are known.
     * Result: {ok, phrase, label, missing: [...], checked} — checked = false when the model isn't downloaded
     * (or this Vosk build can't look words up): the phrase is then saved without a check.
     */
    fun setPhrase(context: Context, raw: String, done: (Map<String, Any?>) -> Unit) {
        val app = context.applicationContext
        val main = Handler(Looper.getMainLooper())
        val p = normalize(raw).ifEmpty { DEFAULT_PHRASE }
        thread(name = "wake-phrase") {
            var checked = false
            var missing = emptyList<String>()
            if (modelReady(app)) {
                try {
                    Model(modelDir(app).absolutePath).use { model ->
                        val found = p.split(' ').associateWith { findWord(model, it) }
                        if (found.values.none { it == null }) {
                            checked = true
                            missing = found.filterValues { it == false }.keys.toList()
                        }
                    }
                } catch (e: Throwable) {
                    Log.w(TAG, "Vocabulary check failed", e)
                }
            }
            val ok = missing.isEmpty()
            if (ok) {
                app.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString(KEY_PHRASE, p).apply()
            }
            main.post {
                if (ok) onPhraseChanged?.invoke()
                done(
                    mapOf(
                        "ok" to ok,
                        "phrase" to p,
                        "label" to label(app),
                        "missing" to missing,
                        "checked" to checked,
                    ),
                )
            }
        }
    }

    /** vosk_model_find_word via reflection (not exposed by every vosk-android version): true/false, null = unknown. */
    private fun findWord(model: Model, word: String): Boolean? {
        val method = LibVosk::class.java.methods.firstOrNull { it.name == "vosk_model_find_word" } ?: return null
        val arg: Any = if (method.parameterTypes.firstOrNull()?.isInstance(model) == true) model else model.pointer
        val id = (method.invoke(null, arg, word) as? Number)?.toInt() ?: return null
        return id >= 0
    }

    fun modelDir(context: Context) = File(context.filesDir, "vosk-ru")
    fun modelReady(context: Context) = File(modelDir(context), ".ready").exists()

    fun isEnabled(context: Context) =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean(KEY_ENABLED, false)

    fun setEnabled(context: Context, on: Boolean) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putBoolean(KEY_ENABLED, on).apply()
        if (on) ensureRunning(context) else context.stopService(Intent(context, WakeWordService::class.java))
    }

    fun micGranted(context: Context) =
        context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

    fun state(context: Context): Map<String, Any?> = mapOf(
        "enabled" to isEnabled(context),
        "model" to when {
            downloading -> "downloading"
            modelReady(context) -> "ready"
            error != null -> "error"
            else -> "none"
        },
        "progress" to progress,
        "error" to error,
        "listening" to listening,
        "mic" to micGranted(context),
        "label" to label(context),
        "phrase" to phrase(context),
    )

    /**
     * Starts the listening service. A microphone foreground service may only be started while the app
     * is in the foreground (Android 14), so this is called from the launcher's onResume.
     */
    fun ensureRunning(context: Context) {
        if (!isEnabled(context) || !modelReady(context) || !micGranted(context)) return
        try {
            context.startForegroundService(Intent(context, WakeWordService::class.java))
        } catch (e: Exception) {
            Log.w(TAG, "Cannot start wake word service", e)
        }
    }

    /** Downloads and unpacks the model in the background; progress via [state]. */
    fun download(context: Context) {
        if (downloading || modelReady(context)) return
        val app = context.applicationContext
        downloading = true
        progress = 0
        error = null
        thread(name = "vosk-download") {
            val zip = File(app.cacheDir, "vosk-ru.zip")
            val tmp = File(app.filesDir, "vosk-ru.tmp")
            try {
                val conn = URL(MODEL_URL).openConnection() as HttpURLConnection
                conn.connectTimeout = 15000
                conn.readTimeout = 30000
                conn.instanceFollowRedirects = true
                if (conn.responseCode != 200) throw IllegalStateException("HTTP ${conn.responseCode}")
                val total = conn.contentLengthLong
                conn.inputStream.use { input ->
                    zip.outputStream().use { out ->
                        val buf = ByteArray(64 * 1024)
                        var done = 0L
                        while (true) {
                            val n = input.read(buf)
                            if (n < 0) break
                            out.write(buf, 0, n)
                            done += n
                            if (total > 0) progress = (done * 90 / total).toInt()
                        }
                    }
                }
                progress = 92
                tmp.deleteRecursively()
                unzipStrippingRoot(zip, tmp)
                File(tmp, ".ready").writeText("vosk-model-small-ru-0.22")
                val dir = modelDir(app)
                dir.deleteRecursively()
                if (!tmp.renameTo(dir)) throw IllegalStateException("rename failed")
                progress = 100
                Log.i(TAG, "Model ready in $dir")
            } catch (e: Exception) {
                Log.w(TAG, "Model download failed", e)
                error = e.message ?: e.javaClass.simpleName
                tmp.deleteRecursively()
            } finally {
                zip.delete()
                downloading = false
            }
            if (modelReady(app)) Handler(Looper.getMainLooper()).post { ensureRunning(app) }
        }
    }

    /** The archive has one top folder (vosk-model-small-ru-0.22/…): its content goes straight into [dest]. */
    private fun unzipStrippingRoot(zip: File, dest: File) {
        val root = dest.canonicalPath + File.separator
        ZipInputStream(zip.inputStream().buffered()).use { zin ->
            while (true) {
                val entry = zin.nextEntry ?: break
                val rel = entry.name.substringAfter('/', "")
                if (rel.isEmpty()) continue
                val out = File(dest, rel)
                if (!out.canonicalPath.startsWith(root)) throw SecurityException("Bad zip entry ${entry.name}")
                if (entry.isDirectory) {
                    out.mkdirs()
                } else {
                    out.parentFile?.mkdirs()
                    out.outputStream().use { zin.copyTo(it) }
                }
            }
        }
    }
}

/**
 * Microphone foreground service: listens for the wake phrase while ignition is ON and the voice prompt
 * is closed. The mic is released while VoiceActivity runs (SpeechRecognizer needs it).
 */
class WakeWordService : Service(), RecognitionListener {

    companion object {
        private const val TAG = "WakeWordService"
        private const val CHANNEL_ID = "wake_word"
        private const val NOTIFICATION_ID = 1002
        private const val SAMPLE_RATE = 16000f
    }

    private val handler = Handler(Looper.getMainLooper())
    private var model: Model? = null
    private var recognizer: Recognizer? = null
    private var speech: SpeechService? = null
    private var pausedUntil = 0L
    private var destroyed = false

    private val ignitionListener: (Boolean) -> Unit = { handler.post { update() } }
    private val visibilityListener: () -> Unit = { handler.post { update() } }
    private val updateRunnable = Runnable { update() }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        if (!startInForeground()) {
            stopSelf()
            return
        }
        CarState.addListener(ignitionListener)
        AppVisibility.addListener(visibilityListener)
        WakeWord.onPhraseChanged = {
            stopListening()
            update()
        }
        val dir = WakeWord.modelDir(this).absolutePath
        thread(name = "vosk-load") {
            try {
                LibVosk.setLogLevel(LogLevel.WARNINGS)
                val m = Model(dir)
                handler.post {
                    if (destroyed) m.close() else {
                        model = m
                        update()
                    }
                }
            } catch (e: Throwable) {
                Log.w(TAG, "Cannot load model", e)
                handler.post { stopSelf() }
            }
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        handler.post { update() }
        // Not sticky: a microphone service can't be restarted from the background on Android 14.
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        destroyed = true
        handler.removeCallbacksAndMessages(null)
        CarState.removeListener(ignitionListener)
        AppVisibility.removeListener(visibilityListener)
        WakeWord.onPhraseChanged = null
        stopListening()
        model?.close()
        model = null
        super.onDestroy()
    }

    private fun update() {
        if (destroyed) return
        if (!WakeWord.isEnabled(this)) {
            stopSelf()
            return
        }
        val now = SystemClock.elapsedRealtime()
        val want = model != null && CarState.ignitionOn && !AppVisibility.voiceActive && now >= pausedUntil
        if (want && speech == null) startListening()
        if (!want && speech != null) stopListening()
        if (now < pausedUntil) {
            handler.removeCallbacks(updateRunnable)
            handler.postDelayed(updateRunnable, pausedUntil - now + 50)
        }
    }

    private fun startListening() {
        val m = model ?: return
        try {
            val rec = Recognizer(m, SAMPLE_RATE, WakeWord.grammar(this))
            val s = SpeechService(rec, SAMPLE_RATE)
            recognizer = rec
            speech = s
            s.startListening(this)
            WakeWord.listening = true
        } catch (e: Exception) {
            Log.w(TAG, "Cannot start listening", e)
            stopListening()
            pauseFor(5000)
        }
    }

    private fun stopListening() {
        try {
            speech?.stop()
            speech?.shutdown()
        } catch (e: Exception) {
            Log.w(TAG, "stop failed", e)
        }
        speech = null
        recognizer?.close()
        recognizer = null
        WakeWord.listening = false
    }

    private fun pauseFor(ms: Long) {
        pausedUntil = SystemClock.elapsedRealtime() + ms
        update()
    }

    private fun check(hypothesis: String?, key: String) {
        val text = try {
            JSONObject(hypothesis ?: return).optString(key)
        } catch (e: Exception) {
            return
        }
        if (text.isBlank() || !WakeWord.matches(this, text)) return
        Log.i(TAG, "Wake phrase: $text")
        // Free the mic first, then open the prompt; listening resumes after it closes (voiceActive -> false).
        stopListening()
        pauseFor(2500)
        VoiceActivity.start(this)
    }

    // ---- org.vosk.android.RecognitionListener (called on the main thread)

    override fun onPartialResult(hypothesis: String?) = check(hypothesis, "partial")

    override fun onResult(hypothesis: String?) = check(hypothesis, "text")

    override fun onFinalResult(hypothesis: String?) = check(hypothesis, "text")

    override fun onError(exception: Exception?) {
        Log.w(TAG, "Recognition error", exception)
        stopListening()
        pauseFor(3000)
    }

    override fun onTimeout() {
        stopListening()
        update()
    }

    private fun startInForeground(): Boolean {
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL_ID, "Голосовая активация", NotificationManager.IMPORTANCE_MIN),
        )
        val openApp = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = Notification.Builder(this, CHANNEL_ID)
            .setContentTitle("Car Launcher")
            .setContentText("Слушаю «${WakeWord.label(this)}»")
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setOngoing(true)
            .setContentIntent(openApp)
            .build()
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE)
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            true
        } catch (e: Exception) {
            Log.w(TAG, "startForeground (microphone) refused", e)
            false
        }
    }
}
