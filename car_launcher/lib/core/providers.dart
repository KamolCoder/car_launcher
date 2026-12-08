import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import 'platform/native_bridge.dart';

final mediaStateProvider = StreamProvider<MediaState>((ref) => NativeBridge.mediaStates());

final carStatusProvider = StreamProvider<CarStatus>((ref) => NativeBridge.carStatus());

final obdStateProvider = StreamProvider<ObdState>((ref) => NativeBridge.obdStates());

/// Nearest camera ahead, refreshed once a second (GPS fixes come at 1 Hz).
final radarProvider = StreamProvider<RadarState>(
  (ref) => Stream.periodic(const Duration(seconds: 1)).asyncMap((_) => NativeBridge.radarState()),
);

final isDashboardProvider = FutureProvider<bool>((ref) => NativeBridge.isDashboard());

/// GPS speed in km/h (m/s · 3.6), filtered against indoor drift and bad fixes:
///  - fix accuracy worse than 20 m or speed accuracy worse than 2 m/s -> unreliable, shown as 0;
///  - hysteresis: starts moving from 5 km/h, back to 0 below 3 km/h (no 0 ↔ 7 jitter at a standstill);
///  - a jump above 15 km/h per second vs the last shown value must be confirmed by the next fix.
/// Emits null when location permission is not granted.
final speedProvider = StreamProvider<double?>((ref) async* {
  var permission = await Geolocator.checkPermission();
  if (permission == LocationPermission.denied) {
    permission = await Geolocator.requestPermission();
  }
  if (permission == LocationPermission.denied ||
      permission == LocationPermission.deniedForever) {
    yield null;
    return;
  }

  final filter = GpsSpeedFilter();
  yield* Geolocator.getPositionStream(
    locationSettings: const LocationSettings(
      accuracy: LocationAccuracy.bestForNavigation,
      distanceFilter: 0,
    ),
  ).map((p) => filter.add(
        kmh: p.speed * 3.6,
        accuracyM: p.accuracy,
        speedAccuracyMs: p.speedAccuracy,
        time: p.timestamp,
      ));
});

/// See [speedProvider].
class GpsSpeedFilter {
  static const maxAccuracyM = 20.0;
  static const maxSpeedAccuracyMs = 2.0;
  static const startKmh = 5.0;
  static const stopKmh = 3.0;
  static const maxChangeKmhPerS = 15.0;

  double _shown = 0;
  DateTime? _shownAt;
  double? _pending;

  double add({required double kmh, required double accuracyM, required double speedAccuracyMs, required DateTime time}) {
    // speedAccuracy is 0 when the device does not report it
    final unreliable = accuracyM <= 0 ||
        accuracyM > maxAccuracyM ||
        (speedAccuracyMs > 0 && speedAccuracyMs > maxSpeedAccuracyMs) ||
        kmh.isNaN ||
        kmh < 0;
    var v = unreliable ? 0.0 : kmh;

    // Hysteresis around zero
    if (_shown == 0 && v < startKmh) v = 0;
    if (_shown > 0 && v < stopKmh) v = 0;

    final last = _shownAt;
    final dt = last == null ? 1.0 : (time.difference(last).inMilliseconds / 1000).clamp(0.2, 10.0);
    final plausible = (v - _shown).abs() <= maxChangeKmhPerS * dt + 5;
    final p = _pending;
    if (plausible || (p != null && (v - p).abs() <= 10)) {
      _shown = v;
      _shownAt = time;
      _pending = null;
    } else {
      _pending = v;
    }
    return _shown;
  }
}

/// Speed for display: OBD when connected (exact, no GPS lag), GPS otherwise.
final currentSpeedProvider = Provider<({double? kmh, bool fromGps})>((ref) {
  final obd = ref.watch(obdStateProvider).when(
        data: (s) => s.connected ? s.values['speed'] : null,
        loading: () => null,
        error: (_, __) => null,
      );
  if (obd != null) return (kmh: obd, fromGps: false);
  final gps = ref.watch(speedProvider).when(
        data: (v) => v,
        loading: () => null,
        error: (_, __) => null,
      );
  return (kmh: gps, fromGps: gps != null);
});

/// Live OBD values (empty map when not connected).
final obdValuesProvider = Provider<Map<String, double>>((ref) => ref.watch(obdStateProvider).when(
      data: (s) => s.connected ? s.values : const <String, double>{},
      loading: () => const <String, double>{},
      error: (_, __) => const <String, double>{},
    ));

/// Logbook counters: live from the OBD stream; when disconnected, still the last pushed values.
final liveLogProvider = Provider<LiveLog>((ref) => ref.watch(obdStateProvider).when(
      data: (s) => s.log,
      loading: () => LiveLog.empty,
      error: (_, __) => LiveLog.empty,
    ));

/// Car settings (limits, tire, VE). Invalidate after LogApi.setSetting.
final carSettingsProvider = FutureProvider<CarSettings>((ref) => LogApi.settings());
