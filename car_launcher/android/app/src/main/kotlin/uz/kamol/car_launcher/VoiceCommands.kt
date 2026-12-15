package uz.kamol.car_launcher

import android.app.Activity
import java.util.Calendar
import java.util.Locale

/**
 * Russian voice commands: recognized phrase -> action + optional spoken reply.
 * Matching is by word stems, most specific groups first (questions, apps, pages, then media).
 */
object VoiceCommands {

    /** Launcher pages, same order as the Flutter PageView. */
    object Page {
        const val HOME = 0
        const val CAR = 1 // car + instruments (one page)
        const val GAUGES = 1
        const val HEALTH = 2
        const val JOURNAL = 3
    }

    /** [launch]: package the voice prompt should open after it has closed itself (see SystemActions.launchFromVoice). */
    class Result(val reply: String?, val understood: Boolean = true, val launch: String? = null)

    private fun has(t: String, vararg stems: String) = stems.any { t.contains(it) }

    /** Tries every recognizer candidate; the first one that matches a command wins. */
    fun handle(activity: Activity, candidates: List<String>): Result {
        for (raw in candidates) {
            val r = handleOne(activity, normalize(raw))
            if (r.understood) return r
        }
        return Result("Не понял команду", understood = false)
    }

    private fun normalize(s: String) = s.lowercase(Locale("ru")).replace('ё', 'е').trim()

    private fun handleOne(a: Activity, t: String): Result {
        // ---- questions about the car
        when {
            has(t, "масл", "техобслуж", "обслуживан", " то ", "до то") || t.endsWith(" то") -> return Result(oilReply())
            has(t, "расход") -> return Result(consumptionReply())
            has(t, "можно ехать", "можно трогаться", "прогрел", "прогрев", "прогрет") -> return Result(warmupReply())
            has(t, "температур", "градус", "охлажд", "антифриз") -> return Result(coolantReply())
            has(t, "напряжен", "аккумулятор", "акб", "зарядк") -> return Result(voltageReply())
            has(t, "запас хода", "бензин", "топлив", "сколько осталось", "сколько хватит", "на сколько хватит") -> return Result(fuelReply())
            has(t, "пробег", "сколько проехал", "проехали") -> return Result(mileageReply())
            has(t, "ошибк", "чек", "check") && !has(t, "покажи", "открой") -> return Result(dtcReply())
            has(t, "который час", "сколько времени", "время") -> return Result(timeReply())
        }

        // ---- apps
        when {
            isYoutube(t) -> return launch(a, AppPackages.YOUTUBE, "YouTube")
            // Before "навигатор / маршрут": "маршрут до мечети" is a search, not just the app
            has(t, "мечет", "мечит", "намазхон", "масжид", "масджид") -> {
                val ok = SystemActions.openSearch(a, "мечеть")
                return Result(if (ok) null else "Не удалось открыть навигатор")
            }
            has(t, "навигатор", "маршрут", "навигац", "карт") -> {
                val ok = SystemActions.openSplit(a, AppPackages.YANDEX_NAVIGATOR)
                return Result(if (ok) null else "Яндекс Навигатор не установлен")
            }
        }

        // ---- launcher pages
        val page = when {
            has(t, "прибор", "спидометр", "тахометр") -> Page.GAUGES
            has(t, "состояни", "диагностик", "здоровье", "ошибк") -> Page.HEALTH
            has(t, "журнал", "заправк", "поездк") -> Page.JOURNAL
            has(t, "машин", "автомобил", "авто") -> Page.CAR
            has(t, "главн", "домой", "лаунчер", "рабочий стол") -> Page.HOME
            else -> null
        }
        if (page != null) {
            VoiceBus.showPage(a, page)
            return Result(null)
        }
        // ---- media
        when {
            has(t, "следующ", "дальше", "переключ", "другую песн", "другой трек", "пропусти", "скип", "next") -> {
                MediaHub.next()
                return Result(null)
            }
            has(t, "предыдущ", "прошл", "верни", "назад") -> {
                MediaHub.previous()
                return Result(null)
            }
            has(t, "пауза", "стоп", "останов", "выключи музык", "хватит музык", "тишин") -> {
                MediaHub.pause()
                return Result(null)
            }
            has(t, "открой музык", "яндекс музык") -> return launch(a, AppPackages.YANDEX_MUSIC, "Яндекс Музыка")
            has(t, "играй", "продолж", "включи музык", "воспроизв", "музык", "плей", "play") -> {
                MediaHub.ensureYandexPlaying()
                MediaHub.play()
                return Result(null)
            }
        }

        return Result(null, understood = false)
    }

    /** The app itself is started by VoiceActivity after it finishes, so the prompt can't pull the launcher back on top. */
    private fun launch(a: Activity, pkg: String, name: String): Result =
        if (a.packageManager.getLaunchIntentForPackage(pkg) != null) Result(null, launch = pkg)
        else Result("$name не установлено")

    /** "ютуб", "ютьюб", "ю туб", "you tube", "YouTube": compare without spaces, hyphens and soft signs. */
    private fun isYoutube(t: String): Boolean {
        val c = t.replace(" ", "").replace("-", "").replace("ь", "").replace("ъ", "")
        return listOf("ютуб", "ютюб", "ютьуб", "youtube", "utube", "ютубе").any { c.contains(it) }
    }

    // ---------------------------------------------------------------- replies

    private fun obdValues(): Map<*, *>? {
        val s = ObdManager.snapshot()
        if (s["status"] != "connected") return null
        return s["values"] as? Map<*, *>
    }

    private fun Double.fmt1() = String.format(Locale("ru"), "%.1f", this)

    private fun oilReply(): String {
        val oil = TripRecorder.serviceList().firstOrNull { it["key"] == "oil" } ?: return "Нет данных о ТО"
        val km = (oil["kmLeft"] as? Double)?.toInt() ?: return "Не отмечена последняя замена масла. Отметьте её в журнале"
        val days = oil["daysLeft"] as? Int
        val byKm = if (km >= 0) "До замены масла $km километров" else "Замена масла просрочена на ${-km} километров"
        return if (days != null && days < 30) "$byKm. По времени осталось $days дней" else byKm
    }

    private fun consumptionReply(): String {
        val eco = EcoMonitor.snapshot()
        val l100 = eco?.get("l100") as? Double
        if (l100 != null) return "Средний расход за последние 20 минут ${l100.fmt1()} литра на сто километров"
        val lph = obdValues()?.get("fuelRate") as? Double ?: return "Нет данных о расходе. Подключите OBD"
        return "Сейчас расход ${lph.fmt1()} литра в час"
    }

    private fun coolantReply(): String {
        val c = obdValues()?.get("coolant") as? Double ?: return "Нет связи с OBD"
        val tail = when {
            c >= 105 -> ". Перегрев! Остановитесь"
            c >= 101 -> ". Горячо"
            c < 70 -> ". Двигатель ещё не прогрет"
            else -> ". Норма"
        }
        return "Температура двигателя ${c.toInt()} градусов$tail"
    }

    /**
     * Engine running: charging norm 13.6-14.6 V. Stopped: resting charge by the usual table
     * 12.7 V 100 %, 12.4 V 75 %, 12.2 V 50 %, 12.0 V 25 %, 11.8 V 0 % (linear in between).
     */
    private fun voltageReply(): String {
        val s = ObdManager.snapshot()
        val values = s["values"] as? Map<*, *> ?: return "Нет связи с OBD"
        val v = values["voltage"] as? Double ?: return "Нет связи с OBD"
        val running = (values["rpm"] as? Double ?: 0.0) > 400 || v >= 13.2
        if (running) {
            val tail = when {
                v < 13.4 -> ". Генератор заряжает слабо"
                v > 14.8 -> ". Перезаряд, проверьте регулятор"
                else -> ". Зарядка в норме"
            }
            return "Напряжение ${v.fmt1()} вольта$tail"
        }
        val table = listOf(11.8 to 0, 12.0 to 25, 12.2 to 50, 12.4 to 75, 12.7 to 100)
        val pct = when {
            v <= table.first().first -> 0
            v >= table.last().first -> 100
            else -> table.zipWithNext().first { (_, b) -> v <= b.first }.let { (a, b) ->
                (a.second + (v - a.first) / (b.first - a.first) * (b.second - a.second)).toInt()
            }
        }
        val tail = if (pct < 40) ". Заведите двигатель, чтобы не разрядить аккумулятор" else ""
        return "Аккумулятор ${v.fmt1()} вольта, примерно $pct процентов$tail"
    }

    /** Cold engine: ~40 °C is enough to drive off gently; full warm-up happens on the move. */
    private fun warmupReply(): String {
        val c = obdValues()?.get("coolant") as? Double ?: return "Нет связи с OBD"
        return when {
            c < 40 -> "Двигатель ${c.toInt()} градусов. Подождите ещё немного на холостых, потом трогайтесь плавно"
            c < 70 -> "Можно ехать. Двигатель ${c.toInt()} градусов, до прогрева не крутите выше трёх тысяч оборотов"
            else -> "Двигатель прогрет, ${c.toInt()} градусов"
        }
    }

    private fun fuelReply(): String {
        val log = TripRecorder.liveSnapshot()
        val left = log["fuelLeft"] as? Double ?: return "Нет данных. Добавьте заправку в журнале"
        val range = log["range"] as? Double
        return if (range != null) {
            "Осталось примерно ${left.toInt()} литров, хватит на ${range.toInt()} километров"
        } else {
            "Осталось примерно ${left.toInt()} литров"
        }
    }

    private fun mileageReply(): String {
        val log = TripRecorder.liveSnapshot()
        val today = log["todayKm"] as? Double ?: 0.0
        val trip = log["tripKm"] as? Double
        return if (trip != null && trip >= 0.1) {
            "Сегодня ${today.fmt1()} километра, в этой поездке ${trip.fmt1()}"
        } else {
            "Сегодня ${today.fmt1()} километра"
        }
    }

    private fun dtcReply(): String {
        val dtc = ObdManager.snapshot()["dtc"] as? Map<*, *>
        val stored = dtc?.get("stored") as? List<*> ?: return "Ошибки ещё не прочитаны"
        if (stored.isEmpty()) return "Ошибок нет"
        return "Ошибок: ${stored.size}. " + stored.joinToString(", ") { it.toString().toCharArray().joinToString(" ") }
    }

    private fun timeReply(): String {
        val c = Calendar.getInstance()
        return "Сейчас ${c.get(Calendar.HOUR_OF_DAY)}:${"%02d".format(c.get(Calendar.MINUTE))}"
    }
}

/** Voice -> launcher UI (page switch). The Flutter side listens on car_launcher/voice. */
object VoiceBus {
    private val listeners = mutableSetOf<(Int) -> Unit>()

    @Volatile
    var pendingPage: Int? = null

    @Synchronized
    fun addListener(l: (Int) -> Unit) {
        listeners.add(l)
    }

    @Synchronized
    fun removeListener(l: (Int) -> Unit) {
        listeners.remove(l)
    }

    fun showPage(a: Activity, page: Int) {
        pendingPage = page
        SystemActions.bringLauncherToFront(a)
        val targets = synchronized(this) { listeners.toList() }
        targets.forEach { it(page) }
    }
}

/** Is a launcher activity on screen (the floating mic hides then). */
object AppVisibility {
    private val listeners = mutableSetOf<() -> Unit>()

    @Volatile
    var launcherVisible = false
        private set

    @Volatile
    var voiceActive = false
        private set

    fun setLauncherVisible(v: Boolean) {
        launcherVisible = v
        fire()
    }

    fun setVoiceActive(v: Boolean) {
        voiceActive = v
        fire()
    }

    @Synchronized
    fun addListener(l: () -> Unit) {
        listeners.add(l)
    }

    @Synchronized
    fun removeListener(l: () -> Unit) {
        listeners.remove(l)
    }

    /** Re-evaluate who listens (e.g. a setting changed). */
    fun refresh() = fire()

    private fun fire() {
        val targets = synchronized(this) { listeners.toList() }
        targets.forEach { it() }
    }
}
