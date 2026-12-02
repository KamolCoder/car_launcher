class AppConfig {
  AppConfig._();

  static const yandexMusic = 'ru.yandex.music';
  static const yandexNavigator = 'ru.yandex.yandexnavi';
  static const yandexMaps = 'ru.yandex.yandexmaps';
  static const youtube = 'com.google.android.youtube';

  // --- Engine (Chevrolet Spark M300, B12D1 1.25 L) for MAP-based fuel rate ---

  /// Engine displacement, liters (B12D1 = 1.206, B10D1 = 0.995).
  static const engineDisplacementL = 1.206;

  /// Volumetric efficiency 0..1. Calibrate: VE_new = VE_old * real_liters / computed_liters per tank.
  static const volumetricEfficiency = 0.80;

  /// Rev limit zone start on the RPM gauge.
  static const redlineRpm = 5500;

  static String appName(String? packageName) {
    if (packageName == null) return '';
    if (packageName == yandexMusic) return 'Яндекс Музыка';
    return packageName;
  }
}
