package uz.kamol.car_launcher

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper

/**
 * Logbook storage.
 *  daily: per-day totals (day = "yyyy-MM-dd", local time)
 *  trips: one row per trip (created once it reaches 0.1 km); v3 adds per-trip details, v4 stops / parked time
 *         (stops shorter than the merge window continue the same trip)
 *  fuel:  refuels; calc_total = cumulative computed fuel counter at that moment (for real-vs-computed)
 *  accel: 0-60 / 0-100 runs
 *  health: one row per day, warm-idle readings (trends)
 *  battery_log: v5, battery voltage every 30 s while the engine is stopped (BatteryGuard), 30 days
 */
class CarDb(context: Context) : SQLiteOpenHelper(context, "car.db", null, 5) {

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
        addTripDetails(db)
        addTripStops(db)
        createBatteryLog(db)
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        if (oldVersion < 2) createHealth(db)
        if (oldVersion < 3) addTripDetails(db)
        if (oldVersion < 4) addTripStops(db)
        if (oldVersion < 5) createBatteryLog(db)
    }

    /** v5: level 0 normal, 1 warning, 2 critical; playing 1 = music was playing. */
    private fun createBatteryLog(db: SQLiteDatabase) {
        db.execSQL(
            "CREATE TABLE IF NOT EXISTS battery_log (ts INTEGER PRIMARY KEY, volt REAL NOT NULL, rpm REAL, " +
                "playing INTEGER NOT NULL, level INTEGER NOT NULL)",
        )
    }

    // ------------------------------------------------------------ battery log

    fun addBatteryLog(ts: Long, volt: Double, rpm: Double?, playing: Boolean, level: Int) {
        writableDatabase.execSQL(
            "INSERT OR REPLACE INTO battery_log (ts, volt, rpm, playing, level) VALUES (?, ?, ?, ?, ?)",
            arrayOf<Any?>(ts, volt, rpm, if (playing) 1 else 0, level),
        )
    }

    fun pruneBatteryLog(beforeTs: Long) {
        writableDatabase.execSQL("DELETE FROM battery_log WHERE ts < ?", arrayOf<Any>(beforeTs))
    }

    fun batteryLog(fromTs: Long): List<Map<String, Any?>> =
        readableDatabase.rawQuery(
            "SELECT ts, volt, playing, level FROM battery_log WHERE ts >= ? ORDER BY ts",
            arrayOf(fromTs.toString()),
        ).use { c ->
            buildList {
                while (c.moveToNext()) {
                    add(
                        mapOf(
                            "ts" to c.getLong(0),
                            "volt" to c.getDouble(1),
                            "playing" to (c.getInt(2) == 1),
                            "level" to c.getInt(3),
                        ),
                    )
                }
            }
        }

    /** v4: stops (ignition off shorter than the merge window) and total parked seconds inside a trip. */
    private fun addTripStops(db: SQLiteDatabase) {
        for ((col, type) in TRIP_STOPS) db.execSQL("ALTER TABLE trips ADD COLUMN $col $type")
    }

    /** v3: per-trip details; NULL for trips recorded before. */
    private fun addTripDetails(db: SQLiteDatabase) {
        for ((col, type) in TRIP_DETAILS) db.execSQL("ALTER TABLE trips ADD COLUMN $col $type")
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

        /**
         * Trip details: odometer at start/end, seconds moving / idling (engine on, < 2 km/h),
         * harsh accel/brake counts, seconds above 3500 rpm, max rpm / coolant, style score 0-100,
         * speed every 10 s ("64,70,72,...", km/h).
         */
        val TRIP_DETAILS = listOf(
            "odo_start" to "REAL", "odo_end" to "REAL", "moving_s" to "REAL", "idle_s" to "REAL",
            "harsh_accel" to "INTEGER", "harsh_brake" to "INTEGER", "high_rpm_s" to "REAL",
            "max_rpm" to "REAL", "max_coolant" to "REAL", "score" to "REAL", "speeds" to "TEXT",
        )

        val TRIP_STOPS = listOf("stops" to "INTEGER", "parked_s" to "REAL")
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

    fun insertTrip(v: ContentValues): Long = writableDatabase.insert("trips", null, v)

    fun updateTrip(id: Long, v: ContentValues) {
        writableDatabase.update("trips", v, "id = ?", arrayOf(id.toString()))
    }

    /** Drops trips shorter than [minKm] except the one still being recorded. */
    fun deleteShortTrips(minKm: Double, keepId: Long) {
        writableDatabase.delete("trips", "km < ? AND id != ?", arrayOf(minKm.toString(), keepId.toString()))
    }

    fun trip(id: Long): Map<String, Any?>? = queryTrips("WHERE id = ?", arrayOf(id.toString())).firstOrNull()

    fun trips(limit: Int): List<Map<String, Any?>> =
        queryTrips("ORDER BY start DESC LIMIT ?", arrayOf(limit.toString()))

    private fun queryTrips(tail: String, args: Array<String>): List<Map<String, Any?>> {
        val extra = (TRIP_DETAILS + TRIP_STOPS).map { it.first }
        return readableDatabase.rawQuery(
            "SELECT id, start, end, km, liters, max_speed, seconds, ${extra.joinToString(", ")} FROM trips $tail",
            args,
        ).use { c ->
            buildList {
                while (c.moveToNext()) {
                    val row = hashMapOf<String, Any?>(
                        "id" to c.getLong(0),
                        "start" to c.getLong(1),
                        "end" to c.getLong(2),
                        "km" to c.getDouble(3),
                        "liters" to c.getDouble(4),
                        "maxSpeed" to c.getDouble(5),
                        "seconds" to c.getDouble(6),
                    )
                    extra.forEachIndexed { i, col ->
                        val k = i + 7
                        row[col] = when {
                            c.isNull(k) -> null
                            col == "speeds" -> c.getString(k)
                            else -> c.getDouble(k)
                        }
                    }
                    add(row)
                }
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
