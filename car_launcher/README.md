# Car Launcher

Car head-unit launcher for Galaxy Tab S9: Yandex Music control via MediaSession, GPS speed, clock, dock,
autostart on ignition (charger connected).

## Setup

```bash
flutter create --org uz.kamol --platforms android car_launcher
cd car_launcher
flutter pub add flutter_riverpod geolocator
```

Copy from this archive over the generated project:

- `lib/` — whole folder (delete generated `lib/main.dart` first)
- `android/app/src/main/AndroidManifest.xml`
- `android/app/src/main/kotlin/uz/kamol/car_launcher/*.kt` (replaces generated `MainActivity.kt`)
- `android/app/src/main/res/xml/*.xml` (device admin policy)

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

- Charger connected for 1.5 s → ignition ON → launcher to front (wakes screen) → Yandex Music play.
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
