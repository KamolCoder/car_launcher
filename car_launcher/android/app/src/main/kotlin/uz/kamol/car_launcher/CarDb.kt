package uz.kamol.car_launcher

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper

/**
 * Logbook storage.
 *  daily: per-day totals (day = "yyyy-MM-dd", local time)
 *  trips: one row per ignition cycle
 *  fuel:  refuels; calc_total = cumulative computed fuel counter at that moment (for real-vs-computed)
 *  accel: 0-60 / 0-100 runs
 *  health: one row per day, warm-idle readings (trends)
 */
class CarDb(context: Context) : SQLiteOpenHelper(context, "car.db", null, 2) {

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL("CREATE TABLE daily (day TEXT PRIMARY KEY, km REAL NOT NULL, liters REAL NOT NULL, seconds REAL NOT NULL)")
        db.execSQL(
            "CREATE TABLE trips (id INTEGER PRIMARY KEY AUTOINCREMENT, start INTEGER NOT NULL, end INTEGER NOT NULL, " +
                "km REAL NOT NULL, liters REAL NOT NULL, max_speed REAL NOT NULL, seconds REAL NOT NULL)",
        )
        db.execSQL(
            "CREATE TABLE fuel (id INTEGER PRIMARY KEY AUTOINCREMENT, ts INTEGER NOT NULL, odo REAL NOT NULL, " +
                "liters REAL NOT NULL, price REAL NOT NULL, full INTEGER NOT NULL, calc_total REAL NOT NULL)",
        )
        db.execSQL("CREATE TABLE accel (id INTEGER PRIMARY KEY AUTOINCREMENT, ts INTEGER NOT NULL, kind INTEGER NOT NULL, seconds REAL NOT NULL)")
        createHealth(db)
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        if (oldVersion < 2) createHealth(db)
    }

    private fun createHealth(db: SQLiteDatabase) {
        db.execSQL(
            "CREATE TABLE IF NOT EXISTS health (day TEXT PRIMARY KEY, " +
                HEALTH_COLUMNS.joinToString(", ") { "$it REAL" } + ")",
        )
    }

    // ------------------------------------------------------------ health

    /** Upsert today's readings; null values keep what is already stored. */
    fun upsertHealth(day: String, values: Map<String, Double?>) {
        val cols = HEALTH_COLUMNS.filter { values[it] != null }
        if (cols.isEmpty()) return
        writableDatabase.execSQL(
            "INSERT INTO health (day, ${cols.joinToString(", ")}) VALUES (?${", ?".repeat(cols.size)}) " +
                "ON CONFLICT(day) DO UPDATE SET " + cols.joinToString(", ") { "$it = excluded.$it" },
            (listOf<Any>(day) + cols.map { values[it]!! }).toTypedArray(),
        )
    }

    fun health(fromDay: String): List<Map<String, Any?>> =
        readableDatabase.rawQuery(
            "SELECT day, ${HEALTH_COLUMNS.joinToString(", ")} FROM health WHERE day >= ? ORDER BY day",
            arrayOf(fromDay),
        ).use { c ->
            buildList {
                while (c.moveToNext()) {
                    val row = HashMap<String, Any?>()
                    row["day"] = c.getString(0)
                    HEALTH_COLUMNS.forEachIndexed { i, col -> row[col] = if (c.isNull(i + 1)) null else c.getDouble(i + 1) }
                    add(row)
                }
            }
        }

    companion object {
        /** Warm-idle averages: trims %, idle rpm and its spread, MAP kPa, charging V; warm-up minutes. */
        val HEALTH_COLUMNS = listOf("ltft", "stft", "idle_rpm", "idle_sd", "map", "volt", "warmup")
    }

    // ------------------------------------------------------------ daily

    fun addDaily(day: String, km: Double, liters: Double, seconds: Double) {
        writableDatabase.execSQL(
            "INSERT INTO daily (day, km, liters, seconds) VALUES (?, ?, ?, ?) " +
                "ON CONFLICT(day) DO UPDATE SET km = km + excluded.km, liters = liters + excluded.liters, " +
                "seconds = seconds + excluded.seconds",
            arrayOf<Any>(day, km, liters, seconds),
        )
    }

    fun daily(fromDay: String): List<Map<String, Any?>> =
        readableDatabase.rawQuery("SELECT day, km, liters, seconds FROM daily WHERE day >= ? ORDER BY day", arrayOf(fromDay))
            .use { c ->
                buildList {
                    while (c.moveToNext()) {
                        add(mapOf("day" to c.getString(0), "km" to c.getDouble(1), "liters" to c.getDouble(2), "seconds" to c.getDouble(3)))
                    }
                }
            }

    fun dailyKm(day: String): Double =
        readableDatabase.rawQuery("SELECT km FROM daily WHERE day = ?", arrayOf(day)).use { c ->
            if (c.moveToFirst()) c.getDouble(0) else 0.0
        }

    fun kmSince(fromDay: String): Double =
        readableDatabase.rawQuery("SELECT COALESCE(SUM(km), 0) FROM daily WHERE day >= ?", arrayOf(fromDay)).use { c ->
            if (c.moveToFirst()) c.getDouble(0) else 0.0
        }

    // ------------------------------------------------------------ trips

    fun insertTrip(start: Long): Long {
        val v = ContentValues().apply {
            put("start", start)
            put("end", start)
            put("km", 0.0)
            put("liters", 0.0)
            put("max_speed", 0.0)
            put("seconds", 0.0)
        }
        return writableDatabase.insert("trips", null, v)
    }

    fun updateTrip(id: Long, end: Long, km: Double, liters: Double, maxSpeed: Double, seconds: Double) {
        val v = ContentValues().apply {
            put("end", end)
            put("km", km)
            put("liters", liters)
            put("max_speed", maxSpeed)
            put("seconds", seconds)
        }
        writableDatabase.update("trips", v, "id = ?", arrayOf(id.toString()))
    }

    fun deleteTrip(id: Long) {
        writableDatabase.delete("trips", "id = ?", arrayOf(id.toString()))
    }

    fun trips(limit: Int): List<Map<String, Any?>> =
        readableDatabase.rawQuery(
            "SELECT id, start, end, km, liters, max_speed, seconds FROM trips ORDER BY start DESC LIMIT ?",
            arrayOf(limit.toString()),
        ).use { c ->
            buildList {
                while (c.moveToNext()) {
                    add(
                        mapOf(
                            "id" to c.getLong(0),
                            "start" to c.getLong(1),
                            "end" to c.getLong(2),
                            "km" to c.getDouble(3),
                            "liters" to c.getDouble(4),
                            "maxSpeed" to c.getDouble(5),
                            "seconds" to c.getDouble(6),
                        ),
                    )
                }
            }
        }

    // ------------------------------------------------------------ fuel

    data class Fuel(
        val id: Long,
        val ts: Long,
        val odo: Double,
        val liters: Double,
        val price: Double,
        val full: Boolean,
        val calcTotal: Double,
    )

    fun addFuel(ts: Long, odo: Double, liters: Double, price: Double, full: Boolean, calcTotal: Double) {
        val v = ContentValues().apply {
            put("ts", ts)
            put("odo", odo)
            put("liters", liters)
            put("price", price)
            put("full", if (full) 1 else 0)
            put("calc_total", calcTotal)
        }
        writableDatabase.insert("fuel", null, v)
    }

    fun deleteFuel(id: Long) {
        writableDatabase.delete("fuel", "id = ?", arrayOf(id.toString()))
    }

    /** Oldest first. */
    fun fuelAll(): List<Fuel> =
        readableDatabase.rawQuery("SELECT id, ts, odo, liters, price, full, calc_total FROM fuel ORDER BY ts", null).use { c ->
            buildList {
                while (c.moveToNext()) {
                    add(Fuel(c.getLong(0), c.getLong(1), c.getDouble(2), c.getDouble(3), c.getDouble(4), c.getInt(5) == 1, c.getDouble(6)))
                }
            }
        }

    // ------------------------------------------------------------ accel

    fun addAccel(ts: Long, kind: Int, seconds: Double) {
        val v = ContentValues().apply {
            put("ts", ts)
            put("kind", kind)
            put("seconds", seconds)
        }
        writableDatabase.insert("accel", null, v)
    }

    fun accel(kind: Int, limit: Int): List<Map<String, Any?>> =
        readableDatabase.rawQuery(
            "SELECT ts, seconds FROM accel WHERE kind = ? ORDER BY ts DESC LIMIT ?",
            arrayOf(kind.toString(), limit.toString()),
        ).use { c ->
            buildList {
                while (c.moveToNext()) add(mapOf("ts" to c.getLong(0), "seconds" to c.getDouble(1)))
            }
        }

    fun bestAccel(kind: Int): Double? =
        readableDatabase.rawQuery("SELECT MIN(seconds) FROM accel WHERE kind = ?", arrayOf(kind.toString())).use { c ->
            if (c.moveToFirst() && !c.isNull(0)) c.getDouble(0) else null
        }
}
