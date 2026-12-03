/// Fuel consumption from live OBD values.
/// The fuel rate itself (L/h, MAF or MAP speed-density) is computed in Kotlin (CarSpec.fuelRate)
/// so the logbook and the UI use the same formula.
library;

double? fuelRateLph(Map<String, double> v) => v['fuelRate'];

/// L/100 km = L/h · 100 / speed. Null below 5 km/h (show L/h instead).
double? fuelPer100Km(Map<String, double> v) {
  final lph = fuelRateLph(v);
  final speed = v['speed'];
  if (lph == null || speed == null || speed < 5) return null;
  return lph * 100 / speed;
}
