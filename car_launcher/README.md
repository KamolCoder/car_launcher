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
