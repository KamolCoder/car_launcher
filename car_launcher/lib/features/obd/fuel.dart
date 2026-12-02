import '../../core/config.dart';

/// Stoichiometric air/fuel ratio for gasoline.
const _afr = 14.7;

/// Gasoline density, g/L.
const _fuelDensity = 740.0;

/// Molar mass of air, g/mol.
const _airMolarMass = 28.97;

/// Universal gas constant, J/(mol·K).
const _gasConstant = 8.314;

/// Air mass flow, g/s. MAF sensor if available, otherwise speed-density from MAP:
///   IMAP = RPM · MAP(kPa) / IAT(K)
///   MAF  = IMAP / 120 · VE · Vd(L) · M_air / R
double? airFlowGs(Map<String, double> v) {
  final maf = v['maf'];
  if (maf != null) return maf;

  final rpm = v['rpm'];
  final map = v['map'];
  final iat = v['iat'];
  if (rpm == null || map == null || iat == null) return null;

  final imap = rpm * map / (iat + 273.15);
  return imap / 120 * AppConfig.volumetricEfficiency * AppConfig.engineDisplacementL * _airMolarMass / _gasConstant;
}

/// Fuel rate, L/h = MAF · 3600 / (AFR · density).
double? fuelRateLph(Map<String, double> v) {
  final air = airFlowGs(v);
  if (air == null) return null;
  // Engine not running
  if ((v['rpm'] ?? 0) < 300) return 0;
  return air * 3600 / (_afr * _fuelDensity);
}

/// L/100 km = L/h · 100 / speed. Null below 5 km/h (use L/h instead).
double? fuelPer100Km(Map<String, double> v) {
  final lph = fuelRateLph(v);
  final speed = v['speed'];
  if (lph == null || speed == null || speed < 5) return null;
  return lph * 100 / speed;
}
