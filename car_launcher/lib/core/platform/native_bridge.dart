import 'dart:typed_data';

import 'package:flutter/services.dart';

/// Snapshot of the active media session (Yandex Music or any other player).
class MediaState {
  const MediaState({
    required this.hasAccess,
    required this.packageName,
    required this.title,
    required this.artist,
    required this.durationMs,
    required this.positionMs,
    required this.playing,
    required this.speed,
    required this.art,
    required this.receivedAt,
  });

  final bool hasAccess;
  final String? packageName;
  final String? title;
  final String? artist;
  final int durationMs;
  final int positionMs;
  final bool playing;
  final double speed;
  final Uint8List? art;
  final DateTime receivedAt;

  bool get hasSession => packageName != null;

  /// position = positionMs + (now - receivedAt) * speed, clamped to duration.
  int currentPositionMs(DateTime now) {
    if (!playing) return positionMs;
    final elapsed = now.difference(receivedAt).inMilliseconds;
    final position = positionMs + (elapsed * speed).round();
    return durationMs > 0 ? position.clamp(0, durationMs) : position;
  }
}

/// Ignition + battery from CarState.kt.
class CarStatus {
  const CarStatus({required this.ignitionOn, required this.batteryLevel, required this.charging});

  static const unknown = CarStatus(ignitionOn: false, batteryLevel: -1, charging: false);

  final bool ignitionOn;

  /// 0..100, -1 = unknown.
  final int batteryLevel;
  final bool charging;
}

enum ObdStatus { idle, noPermission, noDevice, connecting, initializing, connected, error }

/// ELM327 state from ObdManager.kt.
class ObdState {
  const ObdState({
    required this.status,
    required this.error,
    required this.deviceName,
    required this.deviceAddress,
    required this.elmVersion,
    required this.protocol,
    required this.supportedPids,
    required this.values,
    required this.hasPermission,
  });

  static const unknown = ObdState(
    status: ObdStatus.idle,
    error: null,
    deviceName: null,
    deviceAddress: null,
    elmVersion: null,
    protocol: null,
    supportedPids: [],
    values: {},
    hasPermission: false,
  );

  final ObdStatus status;
  final String? error;
  final String? deviceName;
  final String? deviceAddress;
  final String? elmVersion;
  final String? protocol;

  /// Mode 01 PIDs reported by the ECU (0100/0120/0140... bitmasks).
  final List<int> supportedPids;

  /// Keys: rpm, speed (km/h), map (kPa), maf (g/s), throttle (%), load (%), coolant (°C), iat (°C),
  /// timing (°), fuel (%), voltage (V, ATRV).
  final Map<String, double> values;
  final bool hasPermission;

  bool get connected => status == ObdStatus.connected;

  static ObdStatus _status(String? s) => switch (s) {
        'no_permission' => ObdStatus.noPermission,
        'no_device' => ObdStatus.noDevice,
        'connecting' => ObdStatus.connecting,
        'initializing' => ObdStatus.initializing,
        'connected' => ObdStatus.connected,
        'error' => ObdStatus.error,
        _ => ObdStatus.idle,
      };

  factory ObdState.fromMap(Map<Object?, Object?> m) => ObdState(
        status: _status(m['status'] as String?),
        error: m['error'] as String?,
        deviceName: m['deviceName'] as String?,
        deviceAddress: m['deviceAddress'] as String?,
        elmVersion: m['elmVersion'] as String?,
        protocol: m['protocol'] as String?,
        supportedPids: [
          for (final p in (m['supportedPids'] as List?) ?? const []) (p as num).toInt(),
        ],
        values: {
          for (final e in ((m['values'] as Map?) ?? const {}).entries)
            e.key as String: (e.value as num).toDouble(),
        },
        hasPermission: m['hasPermission'] as bool? ?? false,
      );
}

class BtDevice {
  const BtDevice(this.name, this.address);

  final String name;
  final String address;

  /// Typical ELM327 clone names.
  bool get looksLikeObd {
    final n = name.toUpperCase();
    return n.contains('OBD') || n.contains('ELM') || n.contains('V-LINK') || n.contains('VLINK');
  }
}

/// Platform channels to the Kotlin side (MainActivity.kt).
class NativeBridge {
  NativeBridge._();

  static const _media = MethodChannel('car_launcher/media');
  static const _mediaState = EventChannel('car_launcher/media_state');
  static const _system = MethodChannel('car_launcher/system');
  static const _ignition = EventChannel('car_launcher/ignition');
  static const _obd = MethodChannel('car_launcher/obd');
  static const _obdState = EventChannel('car_launcher/obd_state');

  // Media commands
  static Future<void> play() => _media.invokeMethod('play');
  static Future<void> pause() => _media.invokeMethod('pause');
  static Future<void> toggle() => _media.invokeMethod('toggle');
  static Future<void> next() => _media.invokeMethod('next');
  static Future<void> previous() => _media.invokeMethod('previous');
  static Future<void> startYandex() => _media.invokeMethod('startYandex');
  static Future<void> seekTo(int positionMs) =>
      _media.invokeMethod('seekTo', {'positionMs': positionMs});

  /// Album art is sent only when the track changes, so the last one is cached here.
  static Stream<MediaState> mediaStates() {
    Uint8List? lastArt;
    return _mediaState.receiveBroadcastStream().map((event) {
      final m = Map<Object?, Object?>.from(event as Map);
      if (m['artChanged'] == true) lastArt = m['art'] as Uint8List?;
      return MediaState(
        hasAccess: m['hasAccess'] as bool? ?? false,
        packageName: m['package'] as String?,
        title: m['title'] as String?,
        artist: m['artist'] as String?,
        durationMs: (m['durationMs'] as num?)?.toInt() ?? 0,
        positionMs: (m['positionMs'] as num?)?.toInt() ?? 0,
        playing: m['playing'] as bool? ?? false,
        speed: (m['speed'] as num?)?.toDouble() ?? 1.0,
        art: lastArt,
        receivedAt: DateTime.now(),
      );
    });
  }

  static Stream<CarStatus> carStatus() => _ignition.receiveBroadcastStream().map((event) {
        final m = Map<Object?, Object?>.from(event as Map);
        return CarStatus(
          ignitionOn: m['on'] as bool? ?? false,
          batteryLevel: (m['level'] as num?)?.toInt() ?? -1,
          charging: m['charging'] as bool? ?? false,
        );
      });

  // OBD (ELM327)
  static Stream<ObdState> obdStates() => _obdState
      .receiveBroadcastStream()
      .map((event) => ObdState.fromMap(Map<Object?, Object?>.from(event as Map)));

  static Future<List<BtDevice>> obdPairedDevices() async {
    final list = await _obd.invokeListMethod<Map<Object?, Object?>>('pairedDevices') ?? const [];
    return [
      for (final m in list) BtDevice(m['name'] as String? ?? '', m['address'] as String? ?? ''),
    ];
  }

  static Future<void> obdSelectDevice(BtDevice device) =>
      _obd.invokeMethod('selectDevice', {'address': device.address, 'name': device.name});
  static Future<void> obdConnect() => _obd.invokeMethod('connect');
  static Future<void> obdDisconnect() => _obd.invokeMethod('disconnect');
  static Future<void> obdRequestPermission() => _obd.invokeMethod('requestPermission');
  static Future<void> openBluetoothSettings() => _obd.invokeMethod('openBluetoothSettings');

  // System
  static Future<bool> hasNotificationAccess() => _bool('hasNotificationAccess');
  static Future<bool> hasOverlayPermission() => _bool('hasOverlayPermission');
  static Future<bool> isDefaultLauncher() => _bool('isDefaultLauncher');
  static Future<bool> isIgnoringBatteryOptimizations() =>
      _bool('isIgnoringBatteryOptimizations');
  static Future<bool> isDeviceAdmin() => _bool('isDeviceAdmin');
  static Future<void> requestDeviceAdmin() => _system.invokeMethod('requestDeviceAdmin');

  static Future<void> openNotificationAccessSettings() =>
      _system.invokeMethod('openNotificationAccessSettings');
  static Future<void> openOverlaySettings() =>
      _system.invokeMethod('openOverlaySettings');
  static Future<void> openHomeSettings() => _system.invokeMethod('openHomeSettings');
  static Future<void> openAppSettings() => _system.invokeMethod('openAppSettings');

  /// True when running in DashboardActivity (split-screen copy of the launcher).
  static Future<bool> isDashboard() => _bool('isDashboard');

  /// Opens [packageName] in split screen next to the launcher dashboard.
  static Future<bool> openSplit(String packageName) async =>
      await _system.invokeMethod<bool>('openSplit', {'package': packageName}) ?? false;

  static Future<void> exitSplit() => _system.invokeMethod('exitSplit');

  static Future<bool> openDialer() => _bool('openDialer');
  static Future<bool> launchApp(String packageName) async =>
      await _system.invokeMethod<bool>('launchApp', {'package': packageName}) ?? false;

  static Future<bool> _bool(String method) async =>
      await _system.invokeMethod<bool>(method) ?? false;
}
