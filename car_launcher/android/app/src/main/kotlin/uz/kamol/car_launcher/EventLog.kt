package uz.kamol.car_launcher

import android.content.Context
import android.content.SharedPreferences
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject

/**
 * Ring buffer of what went wrong in the car (OBD drops, service restarts, crashes, battery alarms),
 * newest last, at most [MAX] entries, kept in SharedPreferences: survives restarts and crashes.
 * Settings -> "Журнал событий" shows it, so after a week it is clear what actually breaks.
 */
object EventLog {
    private const val TAG = "EventLog"
    private const val PREFS = "event_log"
    private const val KEY = "events"
    private const val MAX = 300

    /** The same message again within this time only bumps the counter of the last entry. */
    private const val MERGE_MS = 10 * 60_000L

    private var prefs: SharedPreferences? = null
    private var crashHandlerSet = false

    @Synchronized
    fun init(context: Context) {
        if (prefs != null) return
        prefs = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (!crashHandlerSet) {
            crashHandlerSet = true
            val previous = Thread.getDefaultUncaughtExceptionHandler()
            Thread.setDefaultUncaughtExceptionHandler { thread, e ->
                // commit(), not apply(): the process is about to die
                add("crash", "${e.javaClass.simpleName}: ${e.message ?: ""} (${thread.name})", sync = true)
                previous?.uncaughtException(thread, e)
            }
        }
    }

    /** [tag]: obd, service, crash, battery, app, ... */
    @Synchronized
    fun add(tag: String, message: String, sync: Boolean = false) {
        val p = prefs ?: return
        try {
            val list = load(p)
            val now = System.currentTimeMillis()
            val last = if (list.length() > 0) list.getJSONObject(list.length() - 1) else null
            if (last != null && last.optString("tag") == tag && last.optString("msg") == message &&
                now - last.optLong("ts") < MERGE_MS
            ) {
                last.put("ts", now)
                last.put("count", last.optInt("count", 1) + 1)
            } else {
                list.put(JSONObject().put("ts", now).put("tag", tag).put("msg", message.take(300)).put("count", 1))
            }
            val trimmed = if (list.length() > MAX) {
                JSONArray().also { out -> for (i in list.length() - MAX until list.length()) out.put(list.get(i)) }
            } else {
                list
            }
            val e = p.edit().putString(KEY, trimmed.toString())
            if (sync) e.commit() else e.apply()
        } catch (e: Exception) {
            Log.w(TAG, "Cannot log", e)
        }
    }

    /** Newest first: {ts, tag, msg, count}. */
    @Synchronized
    fun list(): List<Map<String, Any?>> {
        val p = prefs ?: return emptyList()
        val list = load(p)
        return (list.length() - 1 downTo 0).map { i ->
            val o = list.getJSONObject(i)
            mapOf("ts" to o.optLong("ts"), "tag" to o.optString("tag"), "msg" to o.optString("msg"), "count" to o.optInt("count", 1))
        }
    }

    @Synchronized
    fun clear() {
        prefs?.edit()?.remove(KEY)?.apply()
    }

    private fun load(p: SharedPreferences): JSONArray = try {
        JSONArray(p.getString(KEY, "[]"))
    } catch (e: Exception) {
        JSONArray()
    }
}
