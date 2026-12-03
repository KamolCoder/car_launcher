class AppConfig {
  AppConfig._();

  static const yandexMusic = 'ru.yandex.music';
  static const yandexNavigator = 'ru.yandex.yandexnavi';
  static const yandexMaps = 'ru.yandex.yandexmaps';
  static const youtube = 'com.google.android.youtube';

  // --- Chevrolet Spark (UzAuto), owner's manual, section 11 "Technical data" ---

  /// Engine B12D2, 1249 cm³.
  static const engineDisplacementL = 1.249;

  /// Volumetric efficiency 0..1 for MAP-based fuel rate.
  /// Calibrate: VE_new = VE_old * real_liters / computed_liters per tank.
  static const volumetricEfficiency = 0.80;

  /// Max power at 6200 (MT) / 6400 (AT) rpm -> red zone on the RPM gauge.
  static const redlineRpm = 6200;

  /// Fuel tank, liters.
  static const fuelTankL = 35.0;

  static String appName(String? packageName) {
    if (packageName == null) return '';
    if (packageName == yandexMusic) return 'Яндекс Музыка';
    return packageName;
  }
}
