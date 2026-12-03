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

/// Speed in km/h: m/s * 3.6. Below 0.5 m/s (~1.8 km/h) treated as 0 (GPS noise).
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

  yield* Geolocator.getPositionStream(
    locationSettings: const LocationSettings(
      accuracy: LocationAccuracy.bestForNavigation,
      distanceFilter: 0,
    ),
  ).map((p) => p.speed < 0.5 ? 0.0 : p.speed * 3.6);
});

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
