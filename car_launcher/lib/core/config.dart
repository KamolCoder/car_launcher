class AppConfig {
  AppConfig._();

  static const yandexMusic = 'ru.yandex.music';
  static const yandexNavigator = 'ru.yandex.yandexnavi';
  static const youtube = 'com.google.android.youtube';

  static const appTitle = 'Incar';

  /// Set by the CI build (build-apk.yml): run number, short commit, date. Empty in local builds.
  static const buildNumber = String.fromEnvironment('BUILD_NUMBER');
  static const buildSha = String.fromEnvironment('BUILD_SHA');
  static const buildDate = String.fromEnvironment('BUILD_DATE');

  /// "сборка 42 · 3cb0894 · 2026-12-15" or "локальная сборка".
  static String get buildLabel => buildNumber.isEmpty
      ? 'локальная сборка'
      : ['сборка $buildNumber', if (buildSha.isNotEmpty) buildSha, if (buildDate.isNotEmpty) buildDate].join(' · ');

  /// Incar Telegram bridge (Cloudflare Worker, see server/telegram/README.md).
  /// Override at build time: flutter run --dart-define=TG_API=https://...
  static const telegramApi = String.fromEnvironment('TG_API', defaultValue: 'https://incar-bot.xperiaray367.workers.dev');

  // --- Chevrolet Spark (UzAuto), owner's manual, section 11 "Technical data" ---
  // Displacement / VE / fuel formula live in Kotlin (CarSpec, TripRecorder settings).

  /// Max power at 6200 rpm (MT) -> red zone on the RPM gauge.
  static const redlineRpm = 6200;

  /// Fuel tank, liters.
  static const fuelTankL = 35.0;

  /// 5-speed manual gear ratios and final drive.
  static const gearRatios = [3.539, 1.864, 1.242, 0.974, 0.781];
  static const finalDrive = 3.905;

  /// Circumference of the stock tire 155/80 R13 (ECU speed is calibrated for it), m:
  /// d = 13·25.4 + 2·155·0.80 = 578.2 mm, C = π·d = 1.8165 m.
  static const stockTireCircumferenceM = 1.8165;

  static String appName(String? packageName) {
    if (packageName == null) return '';
    if (packageName == yandexMusic) return 'Яндекс Музыка';
    return packageName;
  }
}
