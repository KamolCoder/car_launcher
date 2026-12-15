# Incar

Car head-unit launcher for Galaxy Tab S9: Yandex Music control via MediaSession, GPS speed, clock, dock,
autostart on ignition (charger connected).

## Setup

```bash
flutter create --org uz.kamol --platforms android car_launcher
cd car_launcher
flutter pub add flutter_riverpod geolocator qr_flutter
```

Copy from this archive over the generated project:

- `lib/` — whole folder (delete generated `lib/main.dart` first)
- `android/app/src/main/AndroidManifest.xml`
- `android/app/src/main/kotlin/uz/kamol/car_launcher/*.kt` (replaces generated `MainActivity.kt`)
- `android/app/src/main/res/xml/*.xml` (device admin policy)
- `android/app/src/main/res/mipmap-*`, `res/values/ic_launcher_background.xml` — Incar icon (replaces the Flutter one;
  regenerate from `tool/logo/mark.svg` with `node tool/logo/gen.js`)

In `android/app/build.gradle.kts` set:

```kotlin
defaultConfig {
    minSdk = 29
}
```

Run: `flutter run --release`

## On the tablet

1. Open the app → Settings (dock) → grant everything marked red:
   notification access, display over other apps, location, default launcher, battery "Unrestricted".
2. Android settings: lock screen "None" or "Swipe", screen timeout 30 s – 1 min.
3. Open Yandex Music once and start any track (so its media session exists).

## Split screen

Dock → «Навигатор» opens Yandex Navigator in split screen next to the launcher.
The home task can't be split, so `DashboardActivity` (same Flutter UI, normal resizeable task) is started
and it launches Navigator with `FLAG_ACTIVITY_LAUNCH_ADJACENT`. Below 900 dp width the UI switches to the
compact layout; «Полный экран» returns to the home launcher.

## Logic

- Charger connected for 1.5 s → ignition ON → launcher to front (wakes screen). Music is not started automatically.
- Charger gone for 8 s → ignition OFF → pause music → close split screen, launcher to front →
  kill background processes of Navigator / Maps / Music / YouTube → screen off (`lockNow`, needs
  «Выключение экрана» = device admin in Settings; without it the system screen timeout applies).
  8 s debounce ignores the power drop while cranking the starter.
  Without root an app can't clear recents; an app with a running foreground service
  (Navigator with an active route) may survive `killBackgroundProcesses`.

## OBD (ELM327 mini)

Bluetooth Classic SPP adapter, `ObdManager.kt`.

1. Pair the adapter in Android Bluetooth settings (PIN 1234 or 0000).
2. Settings → «OBD-адаптер» → allow Bluetooth → «Выбрать» → pick the adapter.
3. Car ignition ON → «Подключить» (manual test) — the screen shows ELM version, protocol,
   the list of PIDs the ECU supports and live values.

- Connects automatically on ignition ON, disconnects on ignition OFF; reconnects with backoff 2→30 s.
- Init: `ATZ ATE0 ATL0 ATS0 ATH0 ATAT1 ATSP0`, then `0100/0120/0140…` bitmasks. The detected protocol
  (`ATDPN`) is saved and used directly next time (`ATSPn`), with fallback to auto.
- Polling: every cycle reads fast PIDs (0C rpm, 0D speed, 0B MAP, 10 MAF — if supported) + one slow item
  (11, 04, 05, 0F, 0E, 2F, `ATRV` battery voltage).

## Logbook (`TripRecorder.kt`, SQLite `car.db`)

Runs in the background service together with OBD, so nothing is lost while the screen is off.

- Distance: trapezoid integration of OBD speed, `km += (v1 + v2) / 2 · Δt(h) · tireFactor`
  (tireFactor = 572.6 / 578.2 for 155/70 R14, 1 for stock 155/80 R13). Gaps > 5 s are skipped.
- Gap fill: PID 31 (km since DTC clear) at connect minus the last stored value = km driven without the app.
- Fuel: `CarSpec.fuelRate` (MAF, or MAP speed-density with VE), `liters += L/h · Δt(h)`.
- Trip = ignition cycle (< 0.1 km dropped). Daily totals flushed every 30 s.
- Refuels: real L/100 km between full tanks vs computed; VE suggestion `VE · real / computed`;
  fuel left = 35 L − computed since last full + partial fills; range = left / (L per km since full).
- Refuel by amount paid: pick 50/100/150/200k or type the sum; liters = sum / price. Price is set in
  Автомобиль and remembered from the last refuel.
- Service: owner's manual intervals (oil 7 500 km / 6 months for severe conditions), editable.
- 0-100 / 0-60: auto, start at standstill, crossing times interpolated between speed samples.
- Gear (5MT): `i = rpm · C · 0.06 / (v · 3.905)`, closest of 3.539 / 1.864 / 1.242 / 0.974 / 0.781 within 10 %.
- Overspeed: red edge glow above limit + tolerance (city 70 / highway 100, +5 by default).

## Parking battery guard (`BatteryGuard.kt`)

Engine stopped, head unit on (key in ACC), music playing: the 12 V battery drains. The ELM327 measures the battery
on OBD pin 16 (`ATRV`) even when the ECU sleeps; if the ECU does not answer `0100`, `ObdManager` stays connected in
voltage-only mode (ATRV every 2 s, `0100` retried every minute).

- Engine running = rpm > 400 or voltage ≥ 13.3 V (alternator).
- Filtered voltage = median of the last 45 s (setting 30/45/60 s): bass hits and the starter dip drop out.
- Warning ≤ 12.10 V (≈ 50 %), critical ≤ 11.90 V (settings, step 0.05 V); back down 0.1 V above the threshold.
- Charge ≈ table on (V + 0.1 V load sag): 11.8 → 0 %, 12.0 → 25 %, 12.2 → 50 %, 12.4 → 75 %, 12.7 → 100 %.
- Rate = least-squares slope of the filtered voltage over the last 15 min (needs 5 min), V/h; before that the
  rate learned from past parkings (EMA 0.7/0.3, first 5 min of surface charge skipped). Time left = (V − critical) / rate.
- Alert: banner over any app (needs «display over other apps») with «Выключить музыку» / «Скрыть», heads-up
  notification with the same buttons, voice (TTS, ducks the music) or a beep. Reminders every 15 min (warning) /
  5 min (critical); optional auto-pause after 5 min at critical.
- `battery_log` table (car.db v5): voltage every 30 s while the engine is stopped, 30 days.

## Internet indicator (`NetMonitor.kt`)

Default network callback; online = `NET_CAPABILITY_VALIDATED` (Android's probe reached the internet).
Status bar: Wi-Fi icon (phone hotspot) when online, amber when connected without internet
(no mobile data / balance on the phone), crossed out without a network.

## Reliability

- `EventLog.kt`: ring buffer (300) of OBD drops, service restarts, crashes (uncaught exceptions),
  battery alarms. The same message within 10 min only bumps a counter. Settings → «Журнал событий».
- Battery trend (Состояние): cranking dip margin over its temperature norm, first 3 vs last 3 starts
  (≥ 6 starts, ≥ 14 days): drop ≥ 0.3 V warn, ≥ 0.6 V bad. Voltage before the start after ≥ 6 h parked:
  < 12.3 V warn, < 12.1 V bad (leak while parked or undercharged).
- `Watchdog.kt`: inexact alarm every ~15 min restarts `CarModeService` if the system killed it.
- OBD speed (`SpeedGuard`): median of the last 3 readings + rate clamp (+15 / −40 km/h per second),
  so a garbled frame never shows as a jump.

## Checks and version

- `.github/workflows/check.yml`: `flutter analyze` + unit tests (`test/`) on every push and PR.
- APK build passes the run number, commit and date (`--dart-define`), shown in Settings next to the title.

## Состояние авто (car health)

Page 3 in the dock. Extra PIDs: 01 (MIL + DTC count), 03 (fuel system loop), 06/07 (STFT/LTFT bank 1),
14 (O2 B1S1). Trouble codes: mode 03 / 07 read on connect and every 5 min, mode 04 clear (refused while moving).

- `HealthMonitor.kt` aggregates warm idle (coolant ≥ 80 °C, speed 0, < 1300 rpm, settled 20 s) over the last
  minute: mean rpm, rpm SD, MAP, STFT, LTFT, load, timing. O2 switches across 0.45 V (0.30/0.60 hysteresis)
  in closed loop. Warm-up = cold start (< 40 °C) → 80 °C. Charging V = mean with rpm > 600.
  One row per day in `car.db` table `health` (trends).
- `health_rules.dart` — norms for B12D2 and the index: 100 − penalties
  (MIL 20; stored code 10 each ≤ 40; pending 5 ≤ 15; overheat 25; slow warm-up 10; charging 7/15;
  LTFT 7/15; STFT 3/10; idle rpm 3/7; unstable idle 5; MAP 5/10; O2 5/10; loop fault 10…).
  85+ Отлично, 70–84 Норма, 50–69 Внимание, < 50 Проверить.
- `dtc_codes.dart` — Russian descriptions of common P0/P2/U codes, group fallback for the rest.

## Home page and driving style

Pages: Главная (big music, big speed + gear, driving-style bar) · Авто (car, weather, logbook cards) ·
Приборы · Состояние · Журнал. Swipe over the music block changes tracks (left = next); pages are turned
by swiping elsewhere or with the dock.

`EcoMonitor.kt` — rolling 20 min window, recomputed every 60 s, needs ≥ 2 km:
- Eco = r ≤ 1.0 → 100 … r ≥ 1.5 → 0, where r = (ΣL / Σkm · 100) / expected(avg speed);
  expected: 10 km/h 9.0 · 25 → 6.6 · 60 → 4.8 · 90 → 5.2 · 120 → 6.5 L/100 (linear in between).
- Smooth = 100 − 8·harsh accel/10 km − 8·harsh brake/10 km − 100·share(rpm > 3500);
  harsh = > +9 / < −11 km/h per second.
- Score = 0.6·Eco + 0.4·Smooth: < 40 red, 40–70 amber, ≥ 70 green.

## Voice commands

Mic button in the dock; optional draggable floating mic over other apps (off by default, Settings → Голосовые команды; ignition ON, launcher not on screen;
toggle in Настройки). Tap → `VoiceActivity` (translucent, own task) → Android `SpeechRecognizer`
(ru-RU, offline preferred) → `VoiceCommands.kt` → TextToSpeech reply.

- Questions: ТО / масло, расход, температура, напряжение (engine off: charge % by the resting table), запас хода /
  бензин, пробег, ошибки, время, «можно ехать?» / «прогрелся?» (< 40 °C wait, 40–70 °C drive gently).
- Apps: ютуб, навигатор / карты (Yandex Navigator, split screen), открой музыку.
- «Мечеть» / «где мечеть»: search «мечеть» in Yandex Navigator (split screen), same as tapping the mosque chip.
- Pages: главная, авто, приборы, состояние, журнал (event channel `car_launcher/voice`).
- Media: следующий / дальше / переключи, назад / предыдущий, пауза / стоп, играй / продолжи / включи музыку.

Offline Russian: Google app → Settings → Voice → Offline speech recognition → Russian.

## Telegram reports

«Состояние» → ✈ sends the diagnostic report (index, trouble codes with descriptions, freeze frame, readings out of
norm) to Telegram through one shared bot. Telegram is not needed on the tablet:

1. ✈ (or Settings → Telegram → «Подключить») shows a QR code `t.me/<bot>?start=<code>` (valid 10 min).
2. Scan it with the phone camera → Telegram opens the bot → **Start**.
3. The tablet polls the server every 2 s and closes the dialog when the chat is linked; the report is sent.

Unlink: Settings → Telegram → «Отключить», or `/stop` in the bot.

- Offline: `TelegramApi.sendOrQueue` keeps the message (up to 30, 3 days) and sends it with a «sent late» note
  when the internet comes back (`BackgroundJobs`, main launcher only).
- Monthly report, once at the first chance in a new month: km, hours, liters, L/100, fuel cost
  (Σ day liters · price of the last refuel before it), cost per km, refuels; Δ% vs the month before.

Backend: Cloudflare Worker + D1 in `server/telegram` (deploy steps in its README). The bot token lives only in the
Worker; the tablet stores a device token (`tg_token` in prefs). Set the Worker URL in `AppConfig.telegramApi`
or build with `--dart-define=TG_API=https://incar-bot.<account>.workers.dev`.
