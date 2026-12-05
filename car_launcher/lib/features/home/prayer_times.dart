import 'dart:math' as math;

/// Prayer times computed on the device (no internet), standard astronomical formulas
/// (same as the PrayTimes.org algorithm):
///
///   D    = Julian day − 2451545.0 (at local noon)
///   g    = 357.529 + 0.98560028·D            (mean anomaly of the sun)
///   q    = 280.459 + 0.98564736·D            (mean longitude)
///   L    = q + 1.915·sin g + 0.020·sin 2g    (ecliptic longitude)
///   e    = 23.439 − 0.00000036·D             (obliquity)
///   RA   = atan2(cos e·sin L, cos L) / 15
///   decl = asin(sin e·sin L)
///   EqT  = q/15 − RA                          (equation of time, hours)
///
///   Dhuhr      = 12 + TZ − lon/15 − EqT
///   T(α)       = acos((−sin α − sin φ·sin δ) / (cos φ·cos δ)) / 15   (hours from noon to sun depression α)
///   Sunrise/Maghrib = Dhuhr ∓ T(0.833°)  (refraction + sun radius)
///   Fajr / Isha     = Dhuhr ∓ T(fajrAngle / ishaAngle)
///   Asr (Hanafi)    = Dhuhr + A,  A = acos((sin(acot(2 + tan|φ − δ|)) − sin φ·sin δ) / (cos φ·cos δ)) / 15
///
/// Defaults for Uzbekistan: Hanafi Asr (shadow = 2× object), Fajr and Isha at 15° below the horizon.
/// Compare with islom.uz; the angles are the only thing to tune.
class PrayerParams {
  const PrayerParams({
    this.fajrAngle = 15,
    this.ishaAngle = 15,
    this.asrShadow = 2,
  });

  static const uzbekistan = PrayerParams();

  final double fajrAngle;
  final double ishaAngle;

  /// 1 = Shafi'i, 2 = Hanafi.
  final int asrShadow;
}

enum Prayer {
  fajr('Бомдод'),
  sunrise('Восход'),
  dhuhr('Пешин'),
  asr('Аср'),
  maghrib('Шом'),
  isha('Хуфтон');

  const Prayer(this.label);

  final String label;

  /// Sunrise ends Fajr but is not a prayer itself.
  bool get isPrayer => this != Prayer.sunrise;
}

class PrayerDay {
  const PrayerDay(this.date, this.times);

  final DateTime date;
  final Map<Prayer, DateTime> times;
}

class PrayerTimes {
  PrayerTimes._();

  static double _rad(double d) => d * math.pi / 180;
  static double _deg(double r) => r * 180 / math.pi;
  static double _fix(double a, double b) {
    final r = a - b * (a / b).floor();
    return r < 0 ? r + b : r;
  }

  static double _julian(int y, int m, int d) {
    if (m <= 2) {
      y -= 1;
      m += 12;
    }
    final a = (y / 100).floor();
    final b = 2 - a + (a / 4).floor();
    return (365.25 * (y + 4716)).floor() +
        (30.6001 * (m + 1)).floor() +
        d +
        b -
        1524.5;
  }

  /// (declination °, equation of time h) for Julian day [jd].
  static (double, double) _sun(double jd) {
    final d = jd - 2451545.0;
    final g = _fix(357.529 + 0.98560028 * d, 360);
    final q = _fix(280.459 + 0.98564736 * d, 360);
    final l = _fix(
      q + 1.915 * math.sin(_rad(g)) + 0.020 * math.sin(_rad(2 * g)),
      360,
    );
    final e = 23.439 - 0.00000036 * d;
    final ra = _fix(
      _deg(
            math.atan2(
              math.cos(_rad(e)) * math.sin(_rad(l)),
              math.cos(_rad(l)),
            ),
          ) /
          15,
      24,
    );
    final decl = _deg(math.asin(math.sin(_rad(e)) * math.sin(_rad(l))));
    final eqt = q / 15 - ra;
    // Normalize to −12..12 h
    return (decl, eqt - 24 * ((eqt + 12) / 24).floor());
  }

  /// Hours between noon and the moment the sun is [angle]° below the horizon; null when it never gets there.
  static double? _t(double angle, double lat, double decl) {
    final c =
        (-math.sin(_rad(angle)) - math.sin(_rad(lat)) * math.sin(_rad(decl))) /
        (math.cos(_rad(lat)) * math.cos(_rad(decl)));
    if (c < -1 || c > 1) return null;
    return _deg(math.acos(c)) / 15;
  }

  static double? _asr(int shadow, double lat, double decl) {
    final alt = _deg(
      math.atan(1 / (shadow + math.tan(_rad((lat - decl).abs())))),
    );
    final c =
        (math.sin(_rad(alt)) - math.sin(_rad(lat)) * math.sin(_rad(decl))) /
        (math.cos(_rad(lat)) * math.cos(_rad(decl)));
    if (c < -1 || c > 1) return null;
    return _deg(math.acos(c)) / 15;
  }

  /// Times for the local calendar day of [date] at [lat], [lon].
  static PrayerDay forDay(
    DateTime date,
    double lat,
    double lon, {
    PrayerParams params = PrayerParams.uzbekistan,
  }) {
    final local = DateTime(date.year, date.month, date.day, 12);
    final tz = local.timeZoneOffset.inMinutes / 60;
    final jd = _julian(local.year, local.month, local.day) + 0.5 - lon / 360;
    final (decl, eqt) = _sun(jd);
    final dhuhr = 12 + tz - lon / 15 - eqt;

    final hours = <Prayer, double?>{
      Prayer.fajr: _t(params.fajrAngle, lat, decl).let((t) => dhuhr - t),
      Prayer.sunrise: _t(0.833, lat, decl).let((t) => dhuhr - t),
      Prayer.dhuhr: dhuhr,
      Prayer.asr: _asr(params.asrShadow, lat, decl).let((t) => dhuhr + t),
      Prayer.maghrib: _t(0.833, lat, decl).let((t) => dhuhr + t),
      Prayer.isha: _t(params.ishaAngle, lat, decl).let((t) => dhuhr + t),
    };
    final midnight = DateTime(date.year, date.month, date.day);
    return PrayerDay(midnight, {
      for (final e in hours.entries)
        if (e.value != null)
          // Rounded to the minute, as published tables do
          e.key: midnight.add(Duration(minutes: (e.value! * 60).round())),
    });
  }

  /// The next prayer after [now] (today's, or tomorrow's Fajr after Isha).
  static (Prayer, DateTime)? next(
    DateTime now,
    double lat,
    double lon, {
    PrayerParams params = PrayerParams.uzbekistan,
  }) {
    for (final day in [now, now.add(const Duration(days: 1))]) {
      final times = forDay(day, lat, lon, params: params).times;
      for (final p in Prayer.values) {
        if (!p.isPrayer) continue;
        final t = times[p];
        if (t != null && t.isAfter(now)) return (p, t);
      }
    }
    return null;
  }
}

extension _Let on double? {
  double? let(double Function(double) f) {
    final v = this;
    return v == null ? null : f(v);
  }
}

/// "1 ч 12 мин", "45 мин", "< 1 мин".
String formatCountdown(Duration d) {
  final m = (d.inSeconds / 60).ceil();
  if (m < 1) return '< 1 мин';
  if (m < 60) return '$m мин';
  final h = m ~/ 60;
  final rest = m % 60;
  return rest == 0 ? '$h ч' : '$h ч $rest мин';
}
