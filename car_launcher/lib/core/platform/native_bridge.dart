import 'dart:typed_data';

import 'package:flutter/services.dart';

/// Nearest camera ahead (RadarService.kt).
class RadarNext {
  RadarNext(Map<Object?, Object?> m)
      : type = (m['type'] as num?)?.toInt() ?? 0,
        distance = (m['distance'] as num?)?.toDouble() ?? 0,
        limit = (m['limit'] as num?)?.toInt() ?? 0,
        limitKnown = m['limitKnown'] == true,
        label = m['label'] as String? ?? '',
        rel = (m['rel'] as num?)?.toDouble() ?? 0,
        over = m['over'] == true,
        alert = m['alert'] == true;

  /// 0 = radar, 1 = radar + camera, 2 = camera (red light / lanes).
  final int type;
  final double distance;
  final int limit;
  final bool limitKnown;
  final String label;

  /// Direction to the camera relative to the heading, degrees (-180..180, negative = left).
  final double rel;

  /// Speed above limit + tolerance.
  final bool over;

  /// Within the warning distance (400 m in town, 700 m on highways).
  final bool alert;

  bool get measuresSpeed => type != 2;
  String get kind => switch (type) { 0 => 'Радар', 1 => 'Радар + камера', _ => 'Камера' };
}

class RadarState {
  RadarState(Map<Object?, Object?> m)
      : enabled = m['enabled'] != false,
        active = m['active'] == true,
        cameras = (m['cameras'] as num?)?.toInt() ?? 1,
        count = (m['count'] as num?)?.toInt() ?? 0,
        next = m['next'] is Map ? RadarNext(m['next'] as Map<Object?, Object?>) : null;

  static final none = RadarState(const {});

  final bool enabled;

  /// GPS is running (ignition ON, permission granted).
  final bool active;

  /// Plain cameras: 0 = off, 1 = icon only, 2 = with sound.
  final int cameras;
  final int count;
  final RadarNext? next;
}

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
  const CarStatus({
    required this.ignitionOn,
    required this.batteryLevel,
    required this.charging,
    this.net = NetState.unknown,
  });

  static const unknown = CarStatus(ignitionOn: false, batteryLevel: -1, charging: false);

  final bool ignitionOn;

  /// Tablet battery: 0..100, -1 = unknown.
  final int batteryLevel;
  final bool charging;
  final NetState net;
}

/// Internet access (NetMonitor.kt). [online] = Android's probe reached the internet, not just Wi-Fi.
enum NetStatus { unknown, none, noInternet, online }

class NetState {
  const NetState(this.status, this.transport);

  NetState.fromMap(Map<Object?, Object?> m)
      : status = switch (m['state']) {
          'none' => NetStatus.none,
          'noInternet' => NetStatus.noInternet,
          'online' => NetStatus.online,
          _ => NetStatus.unknown,
        },
        transport = m['transport'] as String?;

  static const unknown = NetState(NetStatus.unknown, null);

  final NetStatus status;

  /// "wifi", "cellular", "other" or null.
  final String? transport;
}

/// voltageOnly: the ECU is silent (key in ACC), only the adapter's battery voltage is read.
enum ObdStatus { idle, noPermission, noDevice, connecting, initializing, connected, voltageOnly, error }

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
    this.log = LiveLog.empty,
    this.health = HealthData.empty,
    this.dtc = DtcState.empty,
    this.eco,
    this.battery = ParkingBattery.empty,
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
  /// timing (°), fuel (%), voltage (V, ATRV), readiness (PID 01 bytes B<<16 | C<<8 | D).
  final Map<String, double> values;
  final bool hasPermission;

  /// Logbook counters (TripRecorder.liveSnapshot), pushed with every OBD update.
  final LiveLog log;

  /// Engine-health aggregates (HealthMonitor.kt).
  final HealthData health;

  /// Trouble codes (modes 03 / 07).
  final DtcState dtc;

  /// Driving style over the last 20 min (EcoMonitor.kt), null = not enough driving.
  final EcoData? eco;

  /// Battery drain with the engine stopped (BatteryGuard.kt).
  final ParkingBattery battery;

  bool get connected => status == ObdStatus.connected;

  static ObdStatus _status(String? s) => switch (s) {
        'no_permission' => ObdStatus.noPermission,
        'no_device' => ObdStatus.noDevice,
        'connecting' => ObdStatus.connecting,
        'initializing' => ObdStatus.initializing,
        'connected' => ObdStatus.connected,
        'voltage_only' => ObdStatus.voltageOnly,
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
        log: LiveLog.fromMap(Map<Object?, Object?>.from((m['log'] as Map?) ?? const {})),
        health: HealthData.fromMap(Map<Object?, Object?>.from((m['health'] as Map?) ?? const {})),
        dtc: DtcState.fromMap(Map<Object?, Object?>.from((m['dtc'] as Map?) ?? const {})),
        eco: m['eco'] == null ? null : EcoData.fromMap(Map<Object?, Object?>.from(m['eco'] as Map)),
        battery: ParkingBattery.fromMap(Map<Object?, Object?>.from((m['battery'] as Map?) ?? const {})),
      );
}

enum BatteryLevel { normal, warning, critical }

/// See BatteryGuard.snapshot(): engine stopped, head unit on -> the 12 V battery drains.
class ParkingBattery {
  const ParkingBattery({
    this.enabled = true,
    this.parked = false,
    this.level = BatteryLevel.normal,
    this.voltage,
    this.percent,
    this.rate,
    this.rateLive = false,
    this.minutesLeft,
    this.parkedMin,
    this.learnedRate,
    this.warnV = 12.1,
    this.critV = 11.9,
  });

  static const empty = ParkingBattery();

  final bool enabled;

  /// Engine stopped and fresh voltage samples (OBD connected or voltage-only).
  final bool parked;
  final BatteryLevel level;

  /// Median of the last hold window, V.
  final double? voltage;

  /// ≈ state of charge from the voltage, %.
  final int? percent;

  /// Discharge rate, V/h (positive = falling): live slope ([rateLive]) or the learned one.
  final double? rate;
  final bool rateLive;

  /// Minutes until [critV] at [rate]; null = no estimate (flat voltage or too little data).
  final double? minutesLeft;
  final double? parkedMin;
  final double? learnedRate;
  final double warnV;
  final double critV;

  factory ParkingBattery.fromMap(Map<Object?, Object?> m) => ParkingBattery(
        enabled: m['enabled'] as bool? ?? true,
        parked: m['parked'] as bool? ?? false,
        level: switch (m['level']) {
          'warning' => BatteryLevel.warning,
          'critical' => BatteryLevel.critical,
          _ => BatteryLevel.normal,
        },
        voltage: _d(m['voltage']),
        percent: (m['percent'] as num?)?.toInt(),
        rate: _d(m['rate']),
        rateLive: m['rateLive'] as bool? ?? false,
        minutesLeft: _d(m['minutesLeft']),
        parkedMin: _d(m['parkedMin']),
        learnedRate: _d(m['learnedRate']),
        warnV: _d(m['warnV']) ?? 12.1,
        critV: _d(m['critV']) ?? 11.9,
      );
}

/// One battery_log row (every 30 s while the engine is stopped).
class BatteryLogPoint {
  const BatteryLogPoint(this.ts, this.volt, this.playing, this.level);

  final DateTime ts;
  final double volt;
  final bool playing;

  /// 0 normal, 1 warning, 2 critical.
  final int level;
}

/// Driving-style score (0..100) and its inputs for the last 20 minutes.
class EcoData {
  const EcoData({
    required this.score,
    required this.eco,
    required this.smooth,
    required this.l100,
    required this.expected,
    required this.km,
    required this.minutes,
    required this.harshAccel,
    required this.harshBrake,
    required this.highRpmPct,
  });

  final double score;
  final double eco;
  final double smooth;
  final double l100;

  /// Spark norm for the window's average speed, L/100km.
  final double expected;
  final double km;
  final double minutes;
  final int harshAccel;
  final int harshBrake;
  final double highRpmPct;

  factory EcoData.fromMap(Map<Object?, Object?> m) => EcoData(
        score: _d(m['score']) ?? 0,
        eco: _d(m['eco']) ?? 0,
        smooth: _d(m['smooth']) ?? 0,
        l100: _d(m['l100']) ?? 0,
        expected: _d(m['expected']) ?? 0,
        km: _d(m['km']) ?? 0,
        minutes: _d(m['minutes']) ?? 0,
        harshAccel: (m['harshAccel'] as num?)?.toInt() ?? 0,
        harshBrake: (m['harshBrake'] as num?)?.toInt() ?? 0,
        highRpmPct: _d(m['highRpmPct']) ?? 0,
      );
}

/// Lowest voltage of one engine start and the coolant temperature then.
class CrankPoint {
  const CrankPoint(this.ts, this.volts, this.coolant);

  final DateTime ts;
  final double volts;
  final double? coolant;
}

/// Battery voltage before the start after a long park ([hours]).
class ParkPoint {
  const ParkPoint(this.ts, this.volts, this.hours);

  final DateTime ts;
  final double volts;
  final double hours;
}

/// See HealthMonitor.snapshot(). Idle values are averages over the last warm-idle minute.
class HealthData {
  const HealthData({
    this.idle = const {},
    this.idleAgeSec,
    this.o2PerTen,
    this.o2Min,
    this.o2Max,
    this.warmupMin,
    this.coolantStart,
    this.runMin,
    this.maxCoolant,
    this.chargingV,
    this.restingV,
    this.crankV,
    this.crankCoolant,
    this.crankAt,
    this.crankHistory = const [],
    this.parkHistory = const [],
    this.baseline = const {},
    this.baselineAt,
    this.baselineProgress,
  });

  static const empty = HealthData();

  /// Keys: rpm, rpmSd, map, stft, ltft, load, timing.
  final Map<String, double> idle;
  final double? idleAgeSec;
  final double? o2PerTen;
  final double? o2Min;
  final double? o2Max;
  final double? warmupMin;
  final double? coolantStart;
  final double? runMin;
  final double? maxCoolant;
  final double? chargingV;
  final double? restingV;

  /// Lowest battery voltage during the last engine start (ELM, OBD pin) and the coolant temperature then.
  final double? crankV;
  final double? crankCoolant;
  final DateTime? crankAt;

  /// Cranking dips of the last starts, oldest first (up to 40).
  final List<CrankPoint> crankHistory;

  /// Voltage just before the start after a park of 6 h and more, oldest first.
  final List<ParkPoint> parkHistory;

  /// Personal warm-idle norm: key (as in [idle]) -> (mean, sd).
  final Map<String, (double, double)> baseline;
  final DateTime? baselineAt;

  /// Warm-idle minutes collected for a new baseline (null = not collecting), out of [baselineSamples].
  final int? baselineProgress;
  static const baselineSamples = 10;

  factory HealthData.fromMap(Map<Object?, Object?> m) => HealthData(
        idle: {
          for (final e in ((m['idle'] as Map?) ?? const {}).entries) e.key as String: (e.value as num).toDouble(),
        },
        idleAgeSec: _d(m['idleAgeSec']),
        o2PerTen: _d(m['o2PerTen']),
        o2Min: _d(m['o2Min']),
        o2Max: _d(m['o2Max']),
        warmupMin: _d(m['warmupMin']),
        coolantStart: _d(m['coolantStart']),
        runMin: _d(m['runMin']),
        maxCoolant: _d(m['maxCoolant']),
        chargingV: _d(m['chargingV']),
        restingV: _d(m['restingV']),
        crankV: _d((m['crank'] as Map?)?['v']),
        crankCoolant: _d((m['crank'] as Map?)?['t']),
        crankAt: (m['crank'] as Map?)?['ts'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(((m['crank'] as Map)['ts'] as num).toInt()),
        crankHistory: [
          for (final e in (m['crankHistory'] as List?) ?? const [])
            CrankPoint(
              DateTime.fromMillisecondsSinceEpoch(((e as Map)['ts'] as num).toInt()),
              (e['v'] as num).toDouble(),
              _d(e['t']),
            ),
        ],
        parkHistory: [
          for (final e in (m['parkHistory'] as List?) ?? const [])
            ParkPoint(
              DateTime.fromMillisecondsSinceEpoch(((e as Map)['ts'] as num).toInt()),
              (e['v'] as num).toDouble(),
              (e['h'] as num).toDouble(),
            ),
        ],
        baseline: {
          for (final e in ((m['baseline'] as Map?) ?? const {}).entries)
            e.key as String: (((e.value as List)[0] as num).toDouble(), ((e.value as List)[1] as num).toDouble()),
        },
        baselineAt: m['baselineTs'] == null ? null : DateTime.fromMillisecondsSinceEpoch((m['baselineTs'] as num).toInt()),
        baselineProgress: (m['baselineProgress'] as num?)?.toInt(),
      );
}

/// Oil top-ups since the last oil change (TripRecorder.oilTopUps).
class OilTopUps {
  const OilTopUps({required this.list, required this.liters, this.km, this.per1000, required this.norm});

  final List<({DateTime ts, double odo, double liters})> list;
  final double liters;

  /// km since the oil change (null = change not marked).
  final double? km;

  /// L per 1000 km, from 500 km after the change.
  final double? per1000;

  /// Owner's manual norm, L per 1000 km.
  final double norm;

  factory OilTopUps.fromMap(Map<Object?, Object?> m) => OilTopUps(
        list: [
          for (final e in (m['list'] as List?) ?? const [])
            (
              ts: DateTime.fromMillisecondsSinceEpoch(((e as Map)['ts'] as num).toInt()),
              odo: (e['odo'] as num).toDouble(),
              liters: (e['liters'] as num).toDouble(),
            ),
        ],
        liters: _d(m['liters']) ?? 0,
        km: _d(m['km']),
        per1000: _d(m['per1000']),
        norm: _d(m['norm']) ?? 0.6,
      );
}

class DtcState {
  const DtcState({this.stored, this.pending, this.readAt, this.message, this.freezeDtc, this.freeze = const {}});

  static const empty = DtcState();

  /// null = not read yet.
  final List<String>? stored;
  final List<String>? pending;
  final DateTime? readAt;

  /// Result of the last clear request.
  final String? message;

  /// Freeze frame (mode 02): the code that stored it and the live-value keys at that moment.
  final String? freezeDtc;
  final Map<String, double> freeze;

  factory DtcState.fromMap(Map<Object?, Object?> m) => DtcState(
        stored: (m['stored'] as List?)?.cast<String>(),
        pending: (m['pending'] as List?)?.cast<String>(),
        readAt: m['ts'] == null ? null : DateTime.fromMillisecondsSinceEpoch((m['ts'] as num).toInt()),
        message: m['message'] as String?,
        freezeDtc: (m['freeze'] as Map?)?['dtc'] as String?,
        freeze: {
          for (final e in (((m['freeze'] as Map?)?['values'] as Map?) ?? const {}).entries)
            e.key as String: (e.value as num).toDouble(),
        },
      );
}

/// One day of warm-idle readings (CarDb.health).
class HealthDay {
  const HealthDay(this.day, this.values);

  final DateTime day;

  /// Keys: ltft, stft, idle_rpm, idle_sd, map, volt, warmup.
  final Map<String, double> values;
}

double? _d(Object? v) => (v as num?)?.toDouble();

/// Live logbook counters.
class LiveLog {
  const LiveLog({
    this.odometer,
    this.odometerSet = false,
    this.todayKm,
    this.tripKm,
    this.tripLiters,
    this.tripSeconds,
    this.sinceRefuelKm,
    this.sinceRefuelLiters,
    this.fuelLeft,
    this.range,
    this.accelState = 'idle',
    this.accelElapsed,
    this.accelLast,
    this.oilKmLeft,
  });

  static const empty = LiveLog();

  final double? odometer;
  final bool odometerSet;
  final double? todayKm;
  final double? tripKm;
  final double? tripLiters;
  final double? tripSeconds;
  final double? sinceRefuelKm;
  final double? sinceRefuelLiters;
  final double? fuelLeft;
  final double? range;

  /// idle | armed | running
  final String accelState;
  final double? accelElapsed;
  final double? accelLast;
  final double? oilKmLeft;

  factory LiveLog.fromMap(Map<Object?, Object?> m) => LiveLog(
        odometer: _d(m['odometer']),
        odometerSet: m['odometerSet'] as bool? ?? false,
        todayKm: _d(m['todayKm']),
        tripKm: _d(m['tripKm']),
        tripLiters: _d(m['tripLiters']),
        tripSeconds: _d(m['tripSeconds']),
        sinceRefuelKm: _d(m['sinceRefuelKm']),
        sinceRefuelLiters: _d(m['sinceRefuelLiters']),
        fuelLeft: _d(m['fuelLeft']),
        range: _d(m['range']),
        accelState: m['accelState'] as String? ?? 'idle',
        accelElapsed: _d(m['accelElapsed']),
        accelLast: _d(m['accelLast']),
        oilKmLeft: _d(m['oilKmLeft']),
      );
}

class DailyEntry {
  const DailyEntry(this.day, this.km, this.liters, this.seconds);

  final DateTime day;
  final double km;
  final double liters;
  final double seconds;
}

class TripEntry {
  const TripEntry({
    required this.start,
    required this.end,
    required this.km,
    required this.liters,
    required this.maxSpeed,
    required this.seconds,
    this.odoStart,
    this.odoEnd,
    this.movingSeconds,
    this.idleSeconds,
    this.harshAccel,
    this.harshBrake,
    this.highRpmSeconds,
    this.maxRpm,
    this.maxCoolant,
    this.score,
    this.speeds = const [],
    this.stops = 0,
    this.parkedSeconds = 0,
    this.state,
  });

  final DateTime start;
  final DateTime end;
  final double km;
  final double liters;
  final double maxSpeed;

  /// Engine running time.
  final double seconds;

  // Details (null for trips recorded before they were added)
  final double? odoStart;
  final double? odoEnd;
  final double? movingSeconds;

  /// Engine running, speed < 2 km/h.
  final double? idleSeconds;
  final int? harshAccel;
  final int? harshBrake;

  /// Time above 3500 rpm.
  final double? highRpmSeconds;
  final double? maxRpm;
  final double? maxCoolant;

  /// Driving style 0-100 (same formula as the 20-min score), null under 2 km.
  final double? score;

  /// Speed every 10 s, km/h.
  final List<int> speeds;

  /// Short stops with the ignition off inside the trip and their total time.
  final int stops;
  final double parkedSeconds;

  /// 'active' (driving now), 'paused' (ignition off, may still continue) or null (finished).
  final String? state;

  bool get hasDetails => movingSeconds != null;

  /// Start..end minus the stops.
  double get drivingSeconds => (end.difference(start).inSeconds - parkedSeconds).clamp(0, double.infinity).toDouble();
}

class FuelEntry {
  const FuelEntry({
    required this.id,
    required this.ts,
    required this.odo,
    required this.liters,
    required this.price,
    required this.full,
    this.real,
    this.computed,
  });

  final int id;
  final DateTime ts;
  final double odo;
  final double liters;

  /// Sum per liter.
  final double price;
  final bool full;

  /// L/100 km between full refuels: real (by liters filled) and computed (by OBD).
  final double? real;
  final double? computed;
}

class FuelStats {
  const FuelStats(this.m);

  final Map<Object?, Object?> m;

  double get monthCost => _d(m['monthCost']) ?? 0;
  double get monthLiters => _d(m['monthLiters']) ?? 0;
  double get monthKm => _d(m['monthKm']) ?? 0;
  double? get costPerKm => _d(m['costPerKm']);
  double? get lastReal => _d(m['lastReal']);
  double? get lastComputed => _d(m['lastComputed']);
  double? get suggestedVe => _d(m['suggestedVe']);
  double get ve => _d(m['ve']) ?? 0.8;
}

class ServiceEntry {
  const ServiceEntry(this.m);

  final Map<Object?, Object?> m;

  String get key => m['key'] as String;
  String get name => m['name'] as String;
  int get intervalKm => (m['intervalKm'] as num).toInt();
  int get intervalMonths => (m['intervalMonths'] as num).toInt();
  double? get lastOdo => _d(m['lastOdo']);
  DateTime? get lastDate =>
      m['lastTs'] == null ? null : DateTime.fromMillisecondsSinceEpoch((m['lastTs'] as num).toInt());
  double? get kmLeft => _d(m['kmLeft']);
  int? get daysLeft => (m['daysLeft'] as num?)?.toInt();
}

class AccelRun {
  const AccelRun(this.ts, this.seconds);

  final DateTime ts;
  final double seconds;
}

class CarSettings {
  const CarSettings(this.m);

  final Map<Object?, Object?> m;

  double get ve => _d(m['ve']) ?? 0.8;

  /// 13 or 14 (rim size).
  int get tire => (m['tire'] as num?)?.toInt() ?? 13;
  int get limitCity => (m['limitCity'] as num?)?.toInt() ?? 70;
  int get limitHighway => (m['limitHighway'] as num?)?.toInt() ?? 100;

  /// 'city' | 'highway'
  String get limitMode => m['limitMode'] as String? ?? 'city';
  int get tolerance => (m['tolerance'] as num?)?.toInt() ?? 5;
  /// Fuel price, sum per liter (0 = not set). Updated by every refuel with a price.
  double get fuelPrice => _d(m['fuelPrice']) ?? 0;
  /// VE corrected automatically on every full refuel (TripRecorder.calibrateVe).
  bool get veAuto => m['veAuto'] as bool? ?? true;

  /// actual / computed liters at the last auto-calibration.
  double? get veLastRatio => _d(m['veLastRatio']);
  DateTime? get veAutoAt =>
      m['veAutoTs'] == null ? null : DateTime.fromMillisecondsSinceEpoch((m['veAutoTs'] as num).toInt());

  /// Home driving widget: 'l100' (consumption) or 'range' (km left on the fuel).
  String get ecoView => m['ecoView'] as String? ?? 'l100';

  /// Home page theme: 'classic' (music + round gauge) or 'sport' (info screen + tachometer with a needle).
  String get homeTheme => m['homeTheme'] as String? ?? 'classic';

  /// Ignition off shorter than this (minutes) continues the same trip.
  int get tripMergeMin => (m['tripMergeMin'] as num?)?.toInt() ?? 30;

  // Home quick strip (Settings → Главный экран)
  bool get prayerShow => m['prayerShow'] as bool? ?? true;
  bool get mosqueShow => m['mosqueShow'] as bool? ?? true;
  bool get fuelShow => m['fuelShow'] as bool? ?? true;

  /// Fuel level (% of the tank) below which the nearest fuel station button appears.
  int get fuelLowPct => (m['fuelLowPct'] as num?)?.toInt() ?? 20;
  int get activeLimit => limitMode == 'highway' ? limitHighway : limitCity;

  /// Telegram bridge (server/telegram): device token issued by the Worker, null = never paired.
  String? get tgToken => m['tgToken'] as String?;

  /// Linked Telegram chat ("@user"), null = not linked.
  String? get tgName => m['tgName'] as String?;

  /// Telegram messages waiting for the internet (JSON list, see TelegramApi.sendOrQueue).
  String? get tgQueue => m['tgQueue'] as String?;

  /// Last month ("YYYY-MM") whose Telegram report was sent.
  String? get tgMonthly => m['tgMonthly'] as String?;

  // Parking battery guard (BatteryGuard.kt)
  bool get batEnabled => m['batEnabled'] as bool? ?? true;

  /// Warning / critical thresholds, V (median over [batHoldS] seconds, engine stopped).
  double get batWarnV => _d(m['batWarnV']) ?? 12.1;
  double get batCritV => _d(m['batCritV']) ?? 11.9;
  int get batHoldS => (m['batHoldS'] as num?)?.toInt() ?? 45;
  bool get batVoice => m['batVoice'] as bool? ?? true;

  /// Pause the music by itself after 5 min at the critical level.
  bool get batAutoPause => m['batAutoPause'] as bool? ?? false;
}

/// Logbook calls (TripRecorder.kt via car_launcher/log).
/// One entry of EventLog.kt: the same message within 10 min is merged ([count]).
class EventEntry {
  const EventEntry({required this.ts, required this.tag, required this.message, required this.count});

  final DateTime ts;

  /// obd, service, crash, battery, app, telegram
  final String tag;
  final String message;
  final int count;
}

class LogApi {
  LogApi._();

  static const _ch = MethodChannel('car_launcher/log');

  static Future<List<Map<Object?, Object?>>> _list(String method, [Map<String, Object?>? args]) async =>
      (await _ch.invokeListMethod<Map<Object?, Object?>>(method, args)) ?? const [];

  static DateTime _ts(Object? v) => DateTime.fromMillisecondsSinceEpoch((v as num).toInt());

  static Future<LiveLog> summary() async =>
      LiveLog.fromMap(await _ch.invokeMapMethod<Object?, Object?>('summary') ?? const {});

  static Future<CarSettings> settings() async =>
      CarSettings(await _ch.invokeMapMethod<Object?, Object?>('settings') ?? const {});

  static Future<void> setSetting(String key, Object? value) =>
      _ch.invokeMethod('setSetting', {'key': key, 'value': value});

  static Future<OilTopUps> oilTopUps() async =>
      OilTopUps.fromMap((await _ch.invokeMapMethod<Object?, Object?>('oilTopUps')) ?? const {});

  static Future<void> addOilTopUp(double liters) => _ch.invokeMethod('addOilTopUp', {'liters': liters});

  static Future<void> deleteOilTopUp(DateTime ts) =>
      _ch.invokeMethod('deleteOilTopUp', {'ts': ts.millisecondsSinceEpoch});

  /// EventLog.kt, newest first.
  static Future<List<EventEntry>> events() async => [
        for (final m in await _list('events'))
          EventEntry(
            ts: _ts(m['ts']),
            tag: m['tag'] as String? ?? '',
            message: m['msg'] as String? ?? '',
            count: (m['count'] as num?)?.toInt() ?? 1,
          ),
      ];

  static Future<void> clearEvents() => _ch.invokeMethod('clearEvents');

  /// Errors on the Flutter side go to the same log (fire and forget).
  static Future<void> logEvent(String tag, String message) async {
    try {
      await _ch.invokeMethod('logEvent', {'tag': tag, 'msg': message});
    } catch (_) {
      // Logging must never throw
    }
  }

  /// Collect a new personal warm-idle norm over the next 10 warm-idle minutes.
  static Future<void> baselineStart() => _ch.invokeMethod('baselineStart');

  static Future<void> baselineClear() => _ch.invokeMethod('baselineClear');

  static Future<void> setOdometer(double km) => _ch.invokeMethod('setOdometer', {'km': km});

  static Future<void> addFuel({required double liters, required double price, required bool full}) =>
      _ch.invokeMethod('addFuel', {'liters': liters, 'price': price, 'full': full});

  static Future<void> deleteFuel(int id) => _ch.invokeMethod('deleteFuel', {'id': id});

  static Future<List<FuelEntry>> fuelList() async => [
        for (final m in await _list('fuelList'))
          FuelEntry(
            id: (m['id'] as num).toInt(),
            ts: _ts(m['ts']),
            odo: _d(m['odo']) ?? 0,
            liters: _d(m['liters']) ?? 0,
            price: _d(m['price']) ?? 0,
            full: m['full'] as bool? ?? false,
            real: _d(m['real']),
            computed: _d(m['computed']),
          ),
      ];

  static Future<FuelStats> fuelStats() async =>
      FuelStats(await _ch.invokeMapMethod<Object?, Object?>('fuelStats') ?? const {});

  static Future<List<ServiceEntry>> serviceList() async =>
      [for (final m in await _list('serviceList')) ServiceEntry(m)];

  static Future<void> serviceDone(String key, {double? odo}) =>
      _ch.invokeMethod('serviceDone', {'key': key, 'odo': odo});

  static Future<void> setServiceInterval(String key, int km, int months) =>
      _ch.invokeMethod('setServiceInterval', {'key': key, 'km': km, 'months': months});

  static Future<List<DailyEntry>> dailyList(int days) async => [
        for (final m in await _list('dailyList', {'days': days}))
          DailyEntry(
            DateTime.parse(m['day'] as String),
            _d(m['km']) ?? 0,
            _d(m['liters']) ?? 0,
            _d(m['seconds']) ?? 0,
          ),
      ];

  static Future<List<TripEntry>> tripList(int limit) async => [
        for (final m in await _list('tripList', {'limit': limit}))
          TripEntry(
            start: _ts(m['start']),
            end: _ts(m['end']),
            km: _d(m['km']) ?? 0,
            liters: _d(m['liters']) ?? 0,
            maxSpeed: _d(m['maxSpeed']) ?? 0,
            seconds: _d(m['seconds']) ?? 0,
            odoStart: _d(m['odo_start']),
            odoEnd: _d(m['odo_end']),
            movingSeconds: _d(m['moving_s']),
            idleSeconds: _d(m['idle_s']),
            harshAccel: _d(m['harsh_accel'])?.round(),
            harshBrake: _d(m['harsh_brake'])?.round(),
            highRpmSeconds: _d(m['high_rpm_s']),
            maxRpm: _d(m['max_rpm']),
            maxCoolant: _d(m['max_coolant']),
            score: _d(m['score']),
            speeds: [
              for (final v in (m['speeds'] as String? ?? '').split(','))
                if (int.tryParse(v) != null) int.parse(v),
            ],
            stops: _d(m['stops'])?.round() ?? 0,
            parkedSeconds: _d(m['parked_s']) ?? 0,
            state: m['state'] as String?,
          ),
      ];

  /// (best 0-100, best 0-60, 0-100 runs newest first)
  static Future<List<BatteryLogPoint>> batteryHistory(int hours) async => [
        for (final m in await _list('batteryHistory', {'hours': hours}))
          BatteryLogPoint(
            _ts(m['ts']),
            (m['volt'] as num).toDouble(),
            m['playing'] == true,
            (m['level'] as num?)?.toInt() ?? 0,
          ),
      ];

  static Future<List<HealthDay>> healthHistory(int days) async => [
        for (final m in await _list('healthHistory', {'days': days}))
          HealthDay(
            DateTime.parse(m['day'] as String),
            {
              for (final e in m.entries)
                if (e.key != 'day' && e.value != null) e.key as String: (e.value as num).toDouble(),
            },
          ),
      ];

  static Future<(double?, double?, List<AccelRun>)> accel() async {
    final m = await _ch.invokeMapMethod<Object?, Object?>('accelList') ?? const {};
    final runs = [
      for (final r in (m['runs100'] as List?) ?? const [])
        AccelRun(_ts((r as Map)['ts']), _d(r['seconds']) ?? 0),
    ];
    return (_d(m['best100']), _d(m['best60']), runs);
  }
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
  static const _voice = EventChannel('car_launcher/voice');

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
          net: m['net'] is Map ? NetState.fromMap(m['net'] as Map<Object?, Object?>) : NetState.unknown,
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
  static Future<void> obdReadDtc() => _obd.invokeMethod('readDtc');
  static Future<void> obdClearDtc() => _obd.invokeMethod('clearDtc');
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

  /// Route to a point in Yandex Navigator (split screen), or any map app when Navigator is missing.
  static Future<bool> openRoute(double lat, double lon, String? name) async =>
      await _system.invokeMethod<bool>('openRoute', {'lat': lat, 'lon': lon, 'name': name}) ?? false;

  /// Map search (e.g. "мечеть") in Yandex Navigator (split screen), or any map app when Navigator is missing.
  static Future<bool> openSearch(String query) async =>
      await _system.invokeMethod<bool>('openSearch', {'query': query}) ?? false;

  static Future<bool> openDialer() => _bool('openDialer');

  /// Launchable apps on the tablet: [{package, label}], sorted by name.
  static Future<List<({String package, String label})>> installedApps() async {
    final list = await _system.invokeListMethod<Object?>('installedApps') ?? const [];
    return [
      for (final e in list)
        if (e is Map) (package: e['package'] as String, label: e['label'] as String),
    ];
  }

  /// App icon as PNG bytes, null if the app is not installed.
  static Future<Uint8List?> appIcon(String packageName, {int size = 96}) =>
      _system.invokeMethod<Uint8List>('appIcon', {'package': packageName, 'size': size});

  /// Dock layout as a JSON array of item ids; null = default layout.
  static Future<String?> dockItems() => _system.invokeMethod<String>('dockItems');
  static Future<void> setDockItems(String? json) => _system.invokeMethod('setDockItems', {'json': json});
  static Future<bool> launchApp(String packageName) async =>
      await _system.invokeMethod<bool>('launchApp', {'package': packageName}) ?? false;

  /// Voice prompt (VoiceActivity) over the current screen.
  static Future<void> startVoice() => _system.invokeMethod('startVoice');
  static Future<bool> voiceFloating() => _bool('voiceFloating');
  static Future<void> setVoiceFloating(bool on) => _system.invokeMethod('setVoiceFloating', {'on': on});

  /// Wake word «Привет, машина»: {enabled, model: none|downloading|ready|error, progress, error, listening, mic, label}.
  static Future<Map<String, dynamic>> wakeState() async {
    final m = await _system.invokeMapMethod<String, dynamic>('wakeState');
    return m ?? const {};
  }

  static Future<void> setWakeEnabled(bool on) => _system.invokeMethod('setWakeEnabled', {'on': on});
  static Future<void> downloadWakeModel() => _system.invokeMethod('downloadWakeModel');

  /// Radar warnings state; polled once a second by [radarProvider].
  static Future<RadarState> radarState() async =>
      RadarState(await _system.invokeMapMethod<Object?, Object?>('radarState') ?? const {});

  /// key: 'enabled' (bool) or 'cameras' (0 off / 1 icon / 2 sound).
  static Future<void> setRadarSetting(String key, Object value) =>
      _system.invokeMethod('setRadarSetting', {'key': key, 'value': value});

  /// Sets the wake phrase; returns {ok, phrase, label, missing: [words unknown to the model], checked}.
  static Future<Map<String, dynamic>> setWakePhrase(String phrase) async =>
      await _system.invokeMapMethod<String, dynamic>('setWakePhrase', {'phrase': phrase}) ?? const {};

  /// Launcher page requested by a voice command (0 = home … 4 = journal).
  static Stream<int> voicePages() => _voice.receiveBroadcastStream().map((e) => (e as num).toInt());

  static Future<bool> _bool(String method) async =>
      await _system.invokeMethod<bool>(method) ?? false;
}
