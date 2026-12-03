import '../../core/config.dart';

/// Current gear of the 5-speed manual from rpm and OBD speed.
///   v(km/h) = rpm / (i_gear · i_final) · C · 60 / 1000
///   => i_gear = rpm · C · 0.06 / (v · i_final)
/// The closest ratio within ±10 % wins; otherwise clutch pressed / neutral -> null.
int? currentGear(Map<String, double> v) {
  final rpm = v['rpm'];
  final speed = v['speed'];
  if (rpm == null || speed == null || speed < 5 || rpm < 700) return null;

  final ratio = rpm * AppConfig.stockTireCircumferenceM * 0.06 / (speed * AppConfig.finalDrive);
  int? best;
  var bestError = 0.10;
  for (var i = 0; i < AppConfig.gearRatios.length; i++) {
    final error = (ratio - AppConfig.gearRatios[i]).abs() / AppConfig.gearRatios[i];
    if (error < bestError) {
      bestError = error;
      best = i + 1;
    }
  }
  return best;
}

/// Economy hint: upshift above 2800 rpm when not accelerating hard (throttle < 60 %).
bool shouldUpshift(Map<String, double> v, int? gear) {
  if (gear == null || gear >= AppConfig.gearRatios.length) return false;
  final rpm = v['rpm'] ?? 0;
  final throttle = v['throttle'] ?? 0;
  return rpm > 2800 && throttle < 60;
}
