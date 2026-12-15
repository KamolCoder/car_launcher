package uz.kamol.car_launcher

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothSocket
import android.content.Context
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.os.Build
import android.util.Log
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.util.UUID
import kotlin.math.abs

/**
 * ELM327 (Bluetooth Classic SPP) client.
 * Connects while ignition is ON (or after a manual "connect"), scans supported mode 01 PIDs, polls them
 * round-robin: every cycle reads all fast PIDs + one slow item.
 * Listeners are called on the worker thread.
 */
object ObdManager {

    private const val TAG = "ObdManager"
    private const val PREFS = "obd"
    private const val KEY_ADDRESS = "address"
    private const val KEY_NAME = "name"
    private const val KEY_PROTOCOL = "protocol"

    private val SPP_UUID: UUID = UUID.fromString("00001101-0000-1000-8000-00805F9B34FB")

    private const val CMD_TIMEOUT_MS = 2_000L
    private const val RESET_TIMEOUT_MS = 5_000L

    /** First 0100 with ATSP0: the ELM tries every protocol, can take ~10 s. */
    private const val SEARCH_TIMEOUT_MS = 15_000L
    private const val MIN_BACKOFF_MS = 2_000L
    private const val MAX_BACKOFF_MS = 30_000L
    private const val MAX_TIMEOUTS_IN_ROW = 3

    /** ECU silent (ACC): battery voltage period, and how long before asking the ECU again. */
    private const val VOLTAGE_ONLY_STEP_MS = 2_000L
    private const val VOLTAGE_ONLY_RETRY_MS = 30_000L

    enum class Status { IDLE, NO_PERMISSION, NO_DEVICE, CONNECTING, INITIALIZING, CONNECTED, ERROR }

    private class Pid(val pid: Int, val key: String, val fast: Boolean, val decode: (IntArray) -> Double?)

    private fun a(d: IntArray) = d.getOrNull(0)
    private fun ab(d: IntArray) = if (d.size >= 2) d[0] * 256 + d[1] else null

    /** Standard SAE J1979 formulas. */
    private val PIDS = listOf(
        Pid(0x0C, "rpm", true) { d -> ab(d)?.let { it / 4.0 } },
        Pid(0x0D, "speed", true) { d -> a(d)?.toDouble() },
        Pid(0x0B, "map", true) { d -> a(d)?.toDouble() },                     // kPa
        Pid(0x10, "maf", true) { d -> ab(d)?.let { it / 100.0 } },           // g/s
        Pid(0x14, "o2", true) { d -> a(d)?.let { it / 200.0 } },              // V, bank 1 sensor 1
        Pid(0x11, "throttle", false) { d -> a(d)?.let { it * 100.0 / 255 } }, // %
        Pid(0x04, "load", false) { d -> a(d)?.let { it * 100.0 / 255 } },     // %
        Pid(0x05, "coolant", false) { d -> a(d)?.let { it - 40.0 } },         // °C
        Pid(0x0F, "iat", false) { d -> a(d)?.let { it - 40.0 } },             // °C
        Pid(0x0E, "timing", false) { d -> a(d)?.let { it / 2.0 - 64 } },      // ° before TDC
        Pid(0x2F, "fuel", false) { d -> a(d)?.let { it * 100.0 / 255 } },     // %
        Pid(0x31, "distClear", false) { d -> ab(d)?.toDouble() },             // km since DTC clear
        Pid(0x06, "stft", false) { d -> a(d)?.let { (it - 128) * 100.0 / 128 } }, // %, bank 1
        Pid(0x07, "ltft", false) { d -> a(d)?.let { (it - 128) * 100.0 / 128 } }, // %, bank 1
        Pid(0x01, "monitor", false) { d -> a(d)?.toDouble() },                // bit 7 = MIL, bits 0-6 = DTC count
        Pid(0x03, "fuelSys", false) { d -> a(d)?.toDouble() },                // 1 open cold, 2 closed, 4 open load...
    )

    private const val DTC_INTERVAL_MS = 5 * 60_000L

    /** Freeze-frame PIDs: rpm, speed, coolant, load, MAP, trims, throttle, IAT, timing, fuel system. */
    private val FREEZE_PIDS = listOf(0x0C, 0x0D, 0x05, 0x04, 0x0B, 0x06, 0x07, 0x11, 0x0F, 0x0E, 0x03)

    private const val MAX_SPEED_KMH = 250.0
    private const val MAX_SPEED_CHANGE_KMH_S = 15.0

    /** ECU did not answer at all (wrong protocol / ignition off). */
    private class EcuException(message: String) : IOException(message)

    private class ElmTimeout(cmd: String) : IOException("Нет ответа на $cmd")

    // --- state (guarded by this) ---
    private var appContext: Context? = null
    private var status = Status.IDLE
    private var error: String? = null
    private var elmVersion: String? = null
    private var protocol: String? = null
    private var supportedPids: List<Int> = emptyList()
    private val values = HashMap<String, Double>()

    /** When the last speed PID answer arrived (for [liveSpeed]). */
    @Volatile
    private var speedAt = 0L

    /** OBD speed in km/h if it was read in the last 3 s, else null (GPS is used then). */
    fun liveSpeed(): Double? =
        if (System.currentTimeMillis() - speedAt < 3000) synchronized(this) { values["speed"] } else null

    /** User pressed "connect": stay connected even with ignition OFF, until ignition goes OFF or disconnect. */
    private var manual = false

    /** Incremented on every start/stop so an old worker notices it is obsolete. */
    @Volatile
    private var generation = 0
    private var worker: Thread? = null

    @Volatile
    private var socket: BluetoothSocket? = null

    private val listeners = mutableSetOf<(Map<String, Any?>) -> Unit>()

    // --- trouble codes (guarded by this)
    private var dtcStored: List<String>? = null
    private var dtcPending: List<String>? = null
    private var dtcTs = 0L
    private var dtcMessage: String? = null

    /** Mode 02 frame 0: the DTC that stored it + conditions at that moment (null = none / not read). */
    private var freezeFrame: Map<String, Any?>? = null

    @Volatile
    private var dtcReadRequested = false

    @Volatile
    private var dtcClearRequested = false

    // ---------------------------------------------------------------- public API

    fun init(context: Context) {
        synchronized(this) {
            if (appContext != null) return
            appContext = context.applicationContext
        }
        // Outside our lock: CarState calls listeners under its own lock (avoids lock-order inversion)
        CarState.addListener { on ->
            if (on) {
                start()
            } else {
                synchronized(this) { manual = false }
                stop()
            }
        }
        if (CarState.ignitionOn) start()
    }

    @Synchronized
    fun addListener(listener: (Map<String, Any?>) -> Unit) {
        listeners.add(listener)
    }

    @Synchronized
    fun removeListener(listener: (Map<String, Any?>) -> Unit) {
        listeners.remove(listener)
    }

    /** Called on activity resume: permission may have just been granted. */
    fun refresh() {
        val shouldRun = synchronized(this) { (CarState.ignitionOn || manual) && worker == null }
        if (shouldRun) start() else publish()
    }

    fun connectNow() {
        synchronized(this) { manual = true }
        stop(publish = false)
        start()
    }

    fun disconnect() {
        synchronized(this) { manual = false }
        stop()
    }

    /** Re-read stored/pending codes on the next poll cycle. */
    fun readDtc() {
        dtcReadRequested = true
    }

    /** Mode 04 on the next poll cycle; refused while the car is moving. Result in snapshot()["dtc"]["message"]. */
    fun clearDtc() {
        dtcClearRequested = true
    }

    @SuppressLint("MissingPermission")
    fun pairedDevices(): List<Map<String, String>> {
        val ctx = appContext ?: return emptyList()
        if (!hasPermission(ctx)) return emptyList()
        val adapter = adapter(ctx) ?: return emptyList()
        return try {
            adapter.bondedDevices.orEmpty().map { mapOf("name" to (it.name ?: it.address), "address" to it.address) }
        } catch (e: SecurityException) {
            emptyList()
        }
    }

    fun selectDevice(address: String, name: String) {
        val ctx = appContext ?: return
        prefs(ctx).edit()
            .putString(KEY_ADDRESS, address)
            .putString(KEY_NAME, name)
            .remove(KEY_PROTOCOL) // new adapter / car -> detect again
            .apply()
        val restart = synchronized(this) { worker != null || CarState.ignitionOn || manual }
        stop(publish = false)
        if (restart) start() else publish()
    }

    fun hasPermission(context: Context): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
            context.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED

    @Synchronized
    fun snapshot(): Map<String, Any?> {
        val ctx = appContext
        val p = ctx?.let { prefs(it) }
        return mapOf(
            "status" to status.name.lowercase(),
            "error" to error,
            "deviceName" to p?.getString(KEY_NAME, null),
            "deviceAddress" to p?.getString(KEY_ADDRESS, null),
            "elmVersion" to elmVersion,
            "protocol" to protocol,
            "supportedPids" to ArrayList(supportedPids),
            "values" to HashMap(values),
            "hasPermission" to (ctx?.let { hasPermission(it) } ?: false),
            "log" to TripRecorder.liveSnapshot(),
            "health" to HealthMonitor.snapshot(),
            "eco" to EcoMonitor.snapshot(),
            "battery" to BatteryGuard.snapshot(),
            "dtc" to mapOf(
                "stored" to dtcStored?.let { ArrayList(it) },
                "pending" to dtcPending?.let { ArrayList(it) },
                "ts" to if (dtcTs == 0L) null else dtcTs,
                "message" to dtcMessage,
                "freeze" to freezeFrame?.let { HashMap(it) },
            ),
        )
    }

    // ---------------------------------------------------------------- lifecycle

    private fun start() {
        val ctx = appContext ?: return
        synchronized(this) {
            if (worker != null) return
            when {
                !hasPermission(ctx) -> setStatus(Status.NO_PERMISSION, null)
                prefs(ctx).getString(KEY_ADDRESS, null) == null -> setStatus(Status.NO_DEVICE, null)
                else -> {
                    val gen = ++generation
                    setStatus(Status.CONNECTING, null)
                    worker = Thread({ runLoop(gen) }, "obd-worker").apply {
                        isDaemon = true
                        start()
                    }
                }
            }
        }
        publish()
    }

    private fun stop(publish: Boolean = true) {
        synchronized(this) {
            generation++
            worker?.interrupt()
            worker = null
            clearSession()
            status = Status.IDLE
            error = null
        }
        closeSocket() // unblocks connect()/read() in the old worker
        if (publish) publish()
    }

    private fun isActive(gen: Int) = generation == gen

    private fun runLoop(gen: Int) {
        var backoff = MIN_BACKOFF_MS
        while (isActive(gen)) {
            try {
                session(gen)
            } catch (e: Exception) {
                if (!isActive(gen)) break
                Log.w(TAG, "OBD session failed", e)
                synchronized(this) {
                    clearSession()
                    setStatus(Status.ERROR, e.message ?: e.javaClass.simpleName)
                }
                publish()
            } finally {
                closeSocket()
            }
            if (!isActive(gen)) break
            try {
                Thread.sleep(backoff)
            } catch (e: InterruptedException) {
                break
            }
            backoff = (backoff * 2).coerceAtMost(MAX_BACKOFF_MS)
        }
    }

    // ---------------------------------------------------------------- session

    private fun session(gen: Int) {
        val ctx = appContext ?: throw IOException("Нет контекста")
        val prefs = prefs(ctx)
        val address = prefs.getString(KEY_ADDRESS, null) ?: throw IOException("Адаптер не выбран")

        synchronized(this) { setStatus(Status.CONNECTING, null) }
        publish()
        val s = openSocket(ctx, address)
        if (!isActive(gen)) return
        val elm = Elm(s.inputStream, s.outputStream)

        synchronized(this) { setStatus(Status.INITIALIZING, null) }
        publish()
        val version = lines(elm.send("ATZ", RESET_TIMEOUT_MS)).firstOrNull { it.contains("ELM") }
        for (cmd in listOf("ATE0", "ATL0", "ATS0", "ATH0", "ATAT1")) elm.send(cmd)

        val savedProtocol = prefs.getString(KEY_PROTOCOL, null)
        elm.send("ATSP${savedProtocol ?: "0"}")
        var supported = scanOrEmpty(elm)
        if (supported.isEmpty() && savedProtocol != null) {
            elm.send("ATSP0")
            supported = scanOrEmpty(elm)
        }
        // Key in ACC (music with the engine off): the ECU is asleep, but the adapter still measures
        // the battery. Watch it for BatteryGuard and retry the ECU now and then.
        while (supported.isEmpty()) {
            watchVoltage(gen, elm)
            if (!isActive(gen)) return
            supported = scanOrEmpty(elm)
        }

        // "A6" = auto-detected protocol 6 -> remember "6", next time ATSP6 directly
        val number = lines(elm.send("ATDPN")).firstOrNull().orEmpty().removePrefix("A").take(1)
        if (number.isNotEmpty() && number != "0") prefs.edit().putString(KEY_PROTOCOL, number).apply()
        val description = lines(elm.send("ATDP")).firstOrNull()?.removePrefix("AUTO, ")

        synchronized(this) {
            elmVersion = version
            protocol = description
            supportedPids = supported
            setStatus(Status.CONNECTED, null)
        }
        TripRecorder.onObdConnected()
        HealthMonitor.onSessionStart()
        publish()
        Log.i(TAG, "Connected: $version, $description, PIDs=${supported.joinToString { "%02X".format(it) }}")

        // ISO 15765 (CAN) = protocols 6..9, A..C: mode 03 replies carry a code-count byte
        poll(gen, elm, supported, can = number.isNotEmpty() && number[0] in "6789ABC")
    }

    private fun poll(gen: Int, elm: Elm, supported: List<Int>, can: Boolean) {
        val fast = PIDS.filter { it.fast && it.pid in supported }
        // null = ATRV (battery voltage measured by the adapter on OBD pin 16)
        val slow: List<Pid?> = PIDS.filter { !it.fast && it.pid in supported } + listOf(null)
        var slowIndex = 0
        var timeoutsInRow = 0
        var lastDtcRead = 0L
        val speedGuard = SpeedGuard()
        val rpmPid = fast.firstOrNull { it.key == "rpm" }
        var stoppedTick = 0

        while (isActive(gen)) {
            if (dtcClearRequested) {
                dtcClearRequested = false
                clearCodes(elm)
                lastDtcRead = 0L
            }
            if (dtcReadRequested || System.currentTimeMillis() - lastDtcRead > DTC_INTERVAL_MS) {
                dtcReadRequested = false
                lastDtcRead = System.currentTimeMillis()
                try {
                    val stored = readCodes(elm, 0x03, can)
                    val pending = readCodes(elm, 0x07, can)
                    val freeze = if (stored.isNotEmpty()) readFreezeFrame(elm) else null
                    synchronized(this) {
                        dtcStored = stored
                        dtcPending = pending
                        dtcTs = lastDtcRead
                        freezeFrame = freeze
                    }
                    publish()
                } catch (e: ElmTimeout) {
                    Log.w(TAG, "DTC read timeout")
                }
            }
            // Engine stopped: only rpm + battery voltage, several times a second, so the cranking dip is
            // caught (HealthMonitor); every 10th cycle one slow PID keeps coolant etc. fresh.
            val engineStopped = synchronized(this) { values["rpm"] }.let { it == null || it < 300 }
            val cycle: List<Pid?> = if (engineStopped && rpmPid != null && stoppedTick++ % 10 != 0) {
                listOf(rpmPid, null)
            } else {
                val c = if (engineStopped && rpmPid != null) listOf(rpmPid, null, slow[slowIndex]) else fast + slow[slowIndex]
                slowIndex = (slowIndex + 1) % slow.size
                c
            }
            val update = HashMap<String, Double>()
            var speedTs: Long? = null
            for (pid in cycle) {
                if (!isActive(gen)) return
                try {
                    if (pid == null) {
                        readVoltage(elm)?.let { update["voltage"] = it }
                    } else {
                        val data = query01(elm, pid.pid)
                        // PID 01 bytes B-D = readiness monitors (supported / incomplete), kept as one number
                        if (pid.pid == 0x01 && data != null && data.size >= 4) {
                            update["readiness"] = ((data[1] shl 16) or (data[2] shl 8) or data[3]).toDouble()
                        }
                        data?.let(pid.decode)?.let {
                            if (pid.key == "speed") {
                                val now = System.currentTimeMillis()
                                val ok = speedGuard.accept(it, now)
                                if (ok != null) {
                                    update["speed"] = ok
                                    speedTs = now
                                    speedAt = now
                                }
                            } else {
                                update[pid.key] = it
                            }
                        }
                    }
                    timeoutsInRow = 0
                } catch (e: ElmTimeout) {
                    if (++timeoutsInRow >= MAX_TIMEOUTS_IN_ROW) throw e
                }
            }
            if (update.isNotEmpty()) {
                val current = synchronized(this) {
                    values.putAll(update)
                    CarSpec.fuelRate(values, TripRecorder.ve)?.let { values["fuelRate"] = it }
                    HashMap(values)
                }
                TripRecorder.onSample(current, speedTs)
                HealthMonitor.onSample(current)
                EcoMonitor.onSample(current, speedTs)
                BatteryGuard.onSample(current)
                publish()
            }
            if (fast.isEmpty()) Thread.sleep(200)
        }
    }

    /**
     * Drops implausible OBD speed readings (a garbled reply or a stale frame showed e.g. 103 km/h at a standstill).
     *  - above 250 km/h: always rejected;
     *  - change vs the last accepted value above 15 km/h per second + 5 km/h margin
     *    (a Spark does 0-100 in ~13 s ≈ 8 km/h/s; hard braking ≈ 30 km/h/s is covered by the confirmation):
     *    held back until the next reading confirms it (within 10 km/h);
     *  - first reading of a session above 10 km/h also needs a confirmation.
     * Not thread-safe: one instance per poll loop.
     */
    private class SpeedGuard {
        private var last: Double? = null
        private var lastTs = 0L
        private var pending: Double? = null

        fun accept(v: Double, now: Long): Double? {
            if (v < 0 || v > MAX_SPEED_KMH) return null
            val prev = last
            val plausible = if (prev == null) {
                v <= 10
            } else {
                val dt = (now - lastTs).coerceAtLeast(100L) / 1000.0
                abs(v - prev) <= MAX_SPEED_CHANGE_KMH_S * dt + 5
            }
            val p = pending
            if (plausible || (p != null && abs(v - p) <= 10)) {
                last = v
                lastTs = now
                pending = null
                return v
            }
            pending = v
            return null
        }
    }

    /** ATSPn + supported-PID scan; empty when the ECU does not answer (no exception). */
    private fun tryScan(elm: Elm, protocol: String): List<Int> = try {
        elm.send("ATSP$protocol")
        scanSupported(elm)
    } catch (e: EcuException) {
        emptyList()
    } catch (e: ElmTimeout) {
        emptyList()
    }

    /**
     * ECU silent: read only ATRV every [VOLTAGE_ONLY_INTERVAL_MS] and feed BatteryGuard; every [ECU_PROBE_MS]
     * try 0100 again. Returns the supported PIDs once the ECU answers (empty if this worker was stopped).
     */
    private fun voltageOnly(gen: Int, elm: Elm): List<Int> {
        synchronized(this) {
            values.clear()
            setStatus(Status.VOLTAGE_ONLY, null)
        }
        publish()
        Log.i(TAG, "ECU silent: voltage-only mode")
        var lastProbe = System.currentTimeMillis()
        var timeoutsInRow = 0
        while (isActive(gen)) {
            try {
                val volt = readVoltage(elm)
                timeoutsInRow = 0
                if (volt != null) {
                    val current = synchronized(this) {
                        values["voltage"] = volt
                        HashMap(values)
                    }
                    BatteryGuard.onSample(current)
                    publish()
                }
            } catch (e: ElmTimeout) {
                if (++timeoutsInRow >= MAX_TIMEOUTS_IN_ROW) throw e
            }
            val now = System.currentTimeMillis()
            if (now - lastProbe >= ECU_PROBE_MS) {
                lastProbe = now
                val found = tryScan(elm, "0")
                if (found.isNotEmpty()) {
                    synchronized(this) { setStatus(Status.INITIALIZING, null) }
                    publish()
                    return found
                }
            }
            try {
                Thread.sleep(VOLTAGE_ONLY_INTERVAL_MS)
            } catch (e: InterruptedException) {
                return emptyList()
            }
        }
        return emptyList()
    }

    // ---------------------------------------------------------------- ELM protocol

    /** Reads 0100, 0120, 0140... bitmasks while "next range supported" bit is set. */
    private fun scanSupported(elm: Elm): List<Int> {
        val result = mutableListOf<Int>()
        var base = 0
        while (base <= 0xC0) {
            val data = query01(elm, base, if (base == 0) SEARCH_TIMEOUT_MS else CMD_TIMEOUT_MS) ?: break
            if (data.size < 4) break
            val mask = (data[0].toLong() shl 24) or (data[1].toLong() shl 16) or
                (data[2].toLong() shl 8) or data[3].toLong()
            for (i in 0 until 32) {
                if (mask and (1L shl (31 - i)) != 0L) result.add(base + i + 1)
            }
            if (base + 0x20 !in result) break
            base += 0x20
        }
        return result
    }

    /** Supported PIDs, empty when the ECU does not answer (asleep in ACC, wrong protocol). */
    private fun scanOrEmpty(elm: Elm): List<Int> = try {
        scanSupported(elm)
    } catch (e: EcuException) {
        emptyList()
    } catch (e: ElmTimeout) {
        emptyList()
    }

    /**
     * ECU silent: only ATRV every [VOLTAGE_ONLY_STEP_MS] for [VOLTAGE_ONLY_RETRY_MS], then the caller
     * asks the ECU again. Status stays ERROR (no live engine data), values hold just the voltage.
     */
    private fun watchVoltage(gen: Int, elm: Elm) {
        synchronized(this) {
            values.clear()
            setStatus(Status.ERROR, "ЭБУ не отвечает (зажигание в ACC?). Слежу за напряжением АКБ")
        }
        publish()
        val until = System.currentTimeMillis() + VOLTAGE_ONLY_RETRY_MS
        var timeoutsInRow = 0
        while (isActive(gen) && System.currentTimeMillis() < until) {
            try {
                readVoltage(elm)?.let { volt ->
                    val current = synchronized(this) {
                        values["voltage"] = volt
                        HashMap(values)
                    }
                    BatteryGuard.onSample(current)
                    publish()
                }
                timeoutsInRow = 0
            } catch (e: ElmTimeout) {
                if (++timeoutsInRow >= MAX_TIMEOUTS_IN_ROW) throw e
            }
            Thread.sleep(VOLTAGE_ONLY_STEP_MS)
        }
    }

    /** Returns data bytes after "41 PID", or null for NO DATA / unsupported. */
    private fun query01(elm: Elm, pid: Int, timeoutMs: Long = CMD_TIMEOUT_MS): IntArray? {
        val raw = elm.send("01%02X".format(pid), timeoutMs)
        val prefix = "41%02X".format(pid)
        for (line in lines(raw)) {
            val hex = line.replace(" ", "").uppercase()
            if (!hex.startsWith(prefix)) continue
            val data = HEX_PREFIX.find(hex.substring(prefix.length))?.value ?: continue
            val n = data.length / 2
            if (n == 0) continue
            return IntArray(n) { data.substring(it * 2, it * 2 + 2).toInt(16) }
        }
        val upper = raw.uppercase()
        if (ECU_ERRORS.any { upper.contains(it) }) throw EcuException("ЭБУ: ${lines(raw).joinToString(" ")}")
        return null
    }

    /**
     * Mode 03 (stored) / 07 (pending). Reply "43 ..." / "47 ...":
     *  CAN: count byte, then 2 bytes per code; multi-frame lines come as "0:...", "1:..." after a length line.
     *  Others: 3 codes (6 bytes) per line, zero padded.
     */
    private fun readCodes(elm: Elm, mode: Int, can: Boolean): List<String> {
        val raw = elm.send("%02X".format(mode), 5_000L)
        val prefix = "%02X".format(0x40 + mode)
        val frames = mutableListOf<String>()
        val multi = StringBuilder()
        for (line in lines(raw)) {
            val hex = line.replace(" ", "").uppercase()
            val m = MULTI_FRAME.find(hex)
            when {
                m != null -> multi.append(m.groupValues[1])
                hex.length <= 3 -> Unit // multi-frame byte count
                else -> frames.add(hex)
            }
        }
        if (multi.isNotEmpty()) frames.add(multi.toString())

        val codes = LinkedHashSet<String>()
        for (f in frames) {
            if (!f.startsWith(prefix)) continue
            var body = f.substring(prefix.length)
            if (can) {
                val n = body.take(2).toIntOrNull(16) ?: continue
                body = body.drop(2).take(n * 4)
            } else {
                body = body.take(12)
            }
            for (i in 0 until body.length / 4) {
                decodeDtc(body.substring(i * 4, i * 4 + 4))?.let(codes::add)
            }
        }
        return codes.toList()
    }

    /** Mode 02 reply "42 PID FRAME data..." -> data bytes, frame 0 only. Null for NO DATA. */
    private fun query02(elm: Elm, pid: Int): IntArray? {
        val raw = elm.send("02%02X00".format(pid))
        val prefix = "42%02X00".format(pid)
        for (line in lines(raw)) {
            val hex = line.replace(" ", "").uppercase()
            if (!hex.startsWith(prefix)) continue
            val data = HEX_PREFIX.find(hex.substring(prefix.length))?.value ?: continue
            val n = data.length / 2
            if (n == 0) continue
            return IntArray(n) { data.substring(it * 2, it * 2 + 2).toInt(16) }
        }
        return null
    }

    /**
     * Freeze frame 0: PID 02 = the DTC that triggered it, then the conditions at that moment
     * with the same decoders as live data. Null when the ECU stored nothing.
     */
    private fun readFreezeFrame(elm: Elm): Map<String, Any?>? {
        val code = query02(elm, 0x02)?.takeIf { it.size >= 2 }?.let { decodeDtc("%02X%02X".format(it[0], it[1])) }
        val values = HashMap<String, Double>()
        for (pid in FREEZE_PIDS) {
            val p = PIDS.firstOrNull { it.pid == pid } ?: continue
            query02(elm, pid)?.let(p.decode)?.let { values[p.key] = it }
        }
        if (code == null && values.isEmpty()) return null
        return mapOf("dtc" to code, "values" to values, "ts" to System.currentTimeMillis())
    }

    /** "0133" -> "P0133": bits 7-6 of the first byte = P/C/B/U. */
    private fun decodeDtc(hex: String): String? {
        val v = hex.toIntOrNull(16) ?: return null
        if (v == 0) return null
        val letter = "PCBU"[(v shr 14) and 3]
        return letter + ((v shr 12) and 3) + "%03X".format(v and 0xFFF)
    }

    private fun clearCodes(elm: Elm) {
        val speed = synchronized(this) { values["speed"] }
        val message = if (speed != null && speed >= 1) {
            "Сброс ошибок — только на стоящей машине"
        } else {
            val ok = try {
                lines(elm.send("04", 5_000L)).any { it.replace(" ", "").startsWith("44") }
            } catch (e: ElmTimeout) {
                false
            }
            if (ok) synchronized(this) { freezeFrame = null }
            if (ok) "Ошибки сброшены" else "ЭБУ не принял сброс (заглушите мотор, зажигание оставьте)"
        }
        synchronized(this) { dtcMessage = message }
        publish()
    }

    private val MULTI_FRAME = Regex("^[0-9A-F]:([0-9A-F]+)$")

    private fun readVoltage(elm: Elm): Double? =
        lines(elm.send("ATRV")).firstOrNull()?.removeSuffix("V")?.trim()?.toDoubleOrNull()

    private val HEX_PREFIX = Regex("^[0-9A-F]+")
    private val ECU_ERRORS = listOf("UNABLE TO CONNECT", "CAN ERROR", "BUS ERROR", "BUS INIT: ...ERROR", "FB ERROR")

    private fun lines(raw: String): List<String> = raw.split('\r', '\n')
        .map { it.trim() }
        .filter { it.isNotEmpty() && !it.startsWith("SEARCHING") && !it.startsWith("BUS INIT") }

    private class Elm(private val input: InputStream, private val output: OutputStream) {
        /** Sends a command and reads until the '>' prompt. */
        fun send(cmd: String, timeoutMs: Long = CMD_TIMEOUT_MS): String {
            while (input.available() > 0) input.read() // drop stale bytes from a previous timeout
            output.write("$cmd\r".toByteArray(Charsets.US_ASCII))
            output.flush()
            val sb = StringBuilder()
            val deadline = System.currentTimeMillis() + timeoutMs
            while (true) {
                if (input.available() > 0) {
                    val b = input.read()
                    if (b < 0) throw IOException("Соединение закрыто")
                    val c = b.toChar()
                    if (c == '>') break
                    if (c != '\u0000') sb.append(c)
                } else {
                    if (System.currentTimeMillis() > deadline) throw ElmTimeout(cmd)
                    Thread.sleep(5)
                }
            }
            return sb.toString()
        }
    }

    // ---------------------------------------------------------------- bluetooth

    @SuppressLint("MissingPermission")
    private fun openSocket(context: Context, address: String): BluetoothSocket {
        if (!hasPermission(context)) throw IOException("Нет разрешения Bluetooth")
        val adapter = adapter(context) ?: throw IOException("Bluetooth недоступен")
        if (!adapter.isEnabled) throw IOException("Bluetooth выключен")
        val device: BluetoothDevice = adapter.getRemoteDevice(address)
        try {
            adapter.cancelDiscovery() // needs BLUETOOTH_SCAN on Android 12+, not critical
        } catch (e: SecurityException) {
            // ignore
        }

        // Clones differ: secure SPP, insecure SPP, raw RFCOMM channel 1
        val factories = listOf<() -> BluetoothSocket>(
            { device.createRfcommSocketToServiceRecord(SPP_UUID) },
            { device.createInsecureRfcommSocketToServiceRecord(SPP_UUID) },
            {
                device.javaClass.getMethod("createRfcommSocket", Int::class.javaPrimitiveType)
                    .invoke(device, 1) as BluetoothSocket
            },
        )
        var last: Exception? = null
        for (factory in factories) {
            val s = try {
                factory()
            } catch (e: Exception) {
                last = e
                continue
            }
            socket = s
            try {
                s.connect()
                return s
            } catch (e: IOException) {
                last = e
                closeSocket()
            }
        }
        throw IOException("Адаптер недоступен: ${last?.message ?: "?"}", last)
    }

    private fun closeSocket() {
        val s = socket ?: return
        socket = null
        try {
            s.close()
        } catch (e: IOException) {
            // ignore
        }
    }

    private fun adapter(context: Context): BluetoothAdapter? =
        context.getSystemService(BluetoothManager::class.java)?.adapter

    private fun prefs(context: Context): SharedPreferences =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    // ---------------------------------------------------------------- helpers

    /** Caller holds the lock. */
    private fun setStatus(newStatus: Status, newError: String?) {
        status = newStatus
        error = newError
    }

    /** Caller holds the lock. */
    private fun clearSession() {
        elmVersion = null
        protocol = null
        supportedPids = emptyList()
        values.clear()
        dtcStored = null
        dtcPending = null
        dtcTs = 0L
        dtcMessage = null
    }

    private fun publish() {
        val (state, targets) = synchronized(this) { snapshot() to listeners.toList() }
        targets.forEach { it(state) }
    }
}
