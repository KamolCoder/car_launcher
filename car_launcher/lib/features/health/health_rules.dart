import 'package:flutter/material.dart';

import '../../core/platform/native_bridge.dart';
import '../../core/theme.dart';

enum HealthStatus { ok, warn, bad, unknown }

Color healthColor(HealthStatus s) => switch (s) {
      HealthStatus.ok => AppColors.ok,
      HealthStatus.warn => AppColors.warning,
      HealthStatus.bad => AppColors.error,
      HealthStatus.unknown => AppColors.textTertiary,
    };

/// Scale for the norm bar: [min..max] with the green zone [okLo..okHi] and amber [warnLo..warnHi].
class HealthBar {
  const HealthBar({
    required this.min,
    required this.max,
    required this.okLo,
    required this.okHi,
    required this.warnLo,
    required this.warnHi,
    this.value,
  });

  final double min;
  final double max;
  final double okLo;
  final double okHi;
  final double warnLo;
  final double warnHi;
  final double? value;

  HealthBar withValue(double? v) =>
      HealthBar(min: min, max: max, okLo: okLo, okHi: okHi, warnLo: warnLo, warnHi: warnHi, value: v);

  HealthStatus status(double v) {
    if (v >= okLo && v <= okHi) return HealthStatus.ok;
    if (v >= warnLo && v <= warnHi) return HealthStatus.warn;
    return HealthStatus.bad;
  }
}

class HealthItem {
  const HealthItem({
    required this.title,
    required this.value,
    required this.status,
    required this.norm,
    this.hint,
    this.bar,
    this.penalty = 0,
  });

  final String title;
  final String value;
  final HealthStatus status;
  final String norm;

  /// What the reading means / what to check.
  final String? hint;
  final HealthBar? bar;

  /// Points taken from the health index.
  final int penalty;
}

class HealthReport {
  const HealthReport({required this.index, required this.items, required this.idleReady, required this.connected});

  /// 0..100, null when OBD is not connected.
  final int? index;
  final List<HealthItem> items;

  /// Warm-idle readings (trims, idle rpm, MAP) are available.
  final bool idleReady;
  final bool connected;

  String get grade => switch (index) {
        null => 'Нет данных',
        >= 85 => 'Отлично',
        >= 70 => 'Норма',
        >= 50 => 'Внимание',
        _ => 'Проверить',
      };

  HealthStatus get status => switch (index) {
        null => HealthStatus.unknown,
        >= 70 => HealthStatus.ok,
        >= 50 => HealthStatus.warn,
        _ => HealthStatus.bad,
      };

  /// Worst items first.
  List<HealthItem> get problems =>
      items.where((i) => i.status == HealthStatus.bad || i.status == HealthStatus.warn).toList()
        ..sort((a, b) => b.penalty.compareTo(a.penalty));
}

// Norms for the B12D2 engine, warm (coolant >= 80 °C), idle, unless stated otherwise.
const coolantBar = HealthBar(min: 40, max: 120, okLo: 80, okHi: 100, warnLo: 70, warnHi: 104);
// ELM measures on the OBD pin: 0.1–0.2 V below the battery terminals.
const chargingBar = HealthBar(min: 12, max: 15.5, okLo: 13.6, okHi: 14.6, warnLo: 13.2, warnHi: 14.9);
const restingBar = HealthBar(min: 11.5, max: 13.2, okLo: 12.4, okHi: 13.0, warnLo: 12.2, warnHi: 13.2);
const idleRpmBar = HealthBar(min: 500, max: 1200, okLo: 700, okHi: 880, warnLo: 620, warnHi: 980);
const idleSdBar = HealthBar(min: 0, max: 150, okLo: 0, okHi: 40, warnLo: 0, warnHi: 80);
const idleMapBar = HealthBar(min: 15, max: 70, okLo: 25, okHi: 40, warnLo: 20, warnHi: 45);
const ltftBar = HealthBar(min: -25, max: 25, okLo: -10, okHi: 10, warnLo: -15, warnHi: 15);
const stftBar = HealthBar(min: -30, max: 30, okLo: -10, okHi: 10, warnLo: -20, warnHi: 20);
const loadBar = HealthBar(min: 0, max: 60, okLo: 15, okHi: 35, warnLo: 10, warnHi: 45);
const timingBar = HealthBar(min: -10, max: 30, okLo: 0, okHi: 20, warnLo: -5, warnHi: 25);

String _f(double v, [int digits = 0]) => v.toStringAsFixed(digits);
String _signed(double v) => '${v > 0 ? '+' : ''}${v.toStringAsFixed(1)}';

/// Builds the report from live OBD values, HealthMonitor aggregates and trouble codes.
HealthReport evaluateHealth(ObdState obd) {
  if (!obd.connected) {
    return const HealthReport(index: null, items: [], idleReady: false, connected: false);
  }
  final v = obd.values;
  final h = obd.health;
  final idle = h.idle;
  final items = <HealthItem>[];
  final running = (v['rpm'] ?? 0) > 400;

  // --- Check Engine + codes
  final monitor = v['monitor']?.toInt();
  final mil = monitor != null && monitor >= 128;
  final ecuCount = monitor == null ? null : monitor & 0x7F;
  final stored = obd.dtc.stored;
  final pending = obd.dtc.pending;
  final storedCount = stored?.length ?? ecuCount;
  items.add(HealthItem(
    title: 'Check Engine',
    value: monitor == null ? '—' : (mil ? 'Горит' : 'Не горит'),
    status: monitor == null ? HealthStatus.unknown : (mil ? HealthStatus.bad : HealthStatus.ok),
    norm: 'Не горит',
    hint: mil ? 'ЭБУ зафиксировал неисправность — смотрите коды ошибок ниже' : null,
    penalty: mil ? 20 : 0,
  ));
  if (storedCount != null || pending != null) {
    final s = storedCount ?? 0;
    final p = pending?.length ?? 0;
    items.add(HealthItem(
      title: 'Ошибки',
      value: p > 0 ? '$s + $p ожид.' : '$s',
      status: s > 0 ? HealthStatus.bad : (p > 0 ? HealthStatus.warn : HealthStatus.ok),
      norm: '0',
      hint: s + p > 0 ? 'Ожидающие — ЭБУ заметил сбой один раз; при повторе станет постоянной' : null,
      penalty: (s * 10).clamp(0, 40) + (p * 5).clamp(0, 15),
    ));
  }

  // --- Readiness monitors (PID 01): after a code clear or battery disconnect they are "not ready"
  // until the ECU finishes its self-tests during normal driving. Informational, no penalty.
  final readiness = v['readiness']?.toInt();
  if (readiness != null) {
    final r = decodeReadiness(readiness);
    final notReady = r.where((m) => !m.ready).map((m) => m.name).toList();
    items.add(HealthItem(
      title: 'Готовность систем',
      value: '${r.length - notReady.length} / ${r.length}',
      status: notReady.isEmpty ? HealthStatus.ok : HealthStatus.warn,
      norm: 'все самотесты пройдены',
      hint: notReady.isEmpty
          ? null
          : 'Не готовы: ${notReady.join(', ')}. Норма после сброса ошибок или отключения АКБ — '
              'поездите 2–3 дня (город + трасса). Если не проходят неделями — проверьте эти системы',
    ));
  }

  // --- Coolant / thermostat
  final coolant = v['coolant'];
  if (coolant != null) {
    final maxC = h.maxCoolant ?? coolant;
    final slowWarmup = (h.runMin ?? 0) > 15 && coolant < 75 && (h.coolantStart ?? 100) < 60;
    final (status, penalty, hint) = switch (maxC) {
      >= 105 => (HealthStatus.bad, 25, 'Был перегрев (${_f(maxC)} °C): уровень ОЖ, вентилятор, помпа, термостат'),
      >= 101 => (HealthStatus.warn, 10, 'Горячо: проверьте уровень антифриза и включение вентилятора'),
      _ when slowWarmup => (HealthStatus.warn, 10, 'Медленный прогрев: термостат, вероятно, открыт постоянно'),
      _ when coolant < 80 => (HealthStatus.ok, 0, 'Прогрев'),
      _ => (HealthStatus.ok, 0, null),
    };
    items.add(HealthItem(
      title: 'Охлаждающая жидкость',
      value: '${_f(coolant)} °C',
      status: status,
      norm: '87–100 °C прогретый',
      hint: hint,
      bar: coolantBar.withValue(coolant),
      penalty: penalty,
    ));
  }
  if (h.warmupMin != null) {
    final w = h.warmupMin!;
    final st = w <= 12 ? HealthStatus.ok : (w <= 20 ? HealthStatus.warn : HealthStatus.bad);
    items.add(HealthItem(
      title: 'Прогрев до 80 °C',
      value: '${_f(w, 1)} мин',
      status: st,
      norm: 'до 10–12 мин в движении',
      hint: st == HealthStatus.ok ? null : 'Долгий прогрев — термостат или мороз',
      penalty: st == HealthStatus.ok ? 0 : 5,
    ));
  }

  // --- Battery / charging
  final charging = h.chargingV ?? (running ? v['voltage'] : null);
  if (charging != null) {
    final st = chargingBar.status(charging);
    items.add(HealthItem(
      title: 'Зарядка (мотор работает)',
      value: '${_f(charging, 2)} В',
      status: st,
      norm: '13.8–14.5 В (ELM: −0.2)',
      hint: switch (st) {
        HealthStatus.ok => null,
        _ when charging < chargingBar.okLo => 'Слабая зарядка: ремень генератора, щётки/регулятор, клеммы',
        _ => 'Перезаряд: регулятор напряжения генератора',
      },
      bar: chargingBar.withValue(charging),
      penalty: switch (st) { HealthStatus.ok => 0, HealthStatus.warn => 7, _ => 15 },
    ));
  }
  final resting = h.restingV ?? (!running ? v['voltage'] : null);
  if (resting != null) {
    final st = restingBar.status(resting);
    items.add(HealthItem(
      title: 'АКБ (мотор заглушен)',
      value: '${_f(resting, 2)} В',
      status: st,
      norm: '12.4–12.7 В',
      hint: st == HealthStatus.ok ? null : 'АКБ разряжена или стареет: зарядить, проверить утечку тока',
      bar: restingBar.withValue(resting),
      penalty: switch (st) { HealthStatus.ok => 0, HealthStatus.warn => 5, _ => 10 },
    ));
  }

  final crank = h.crankV;
  if (crank != null) {
    final limit = crankLimitV(h.crankCoolant);
    final st = crank >= limit + 0.3
        ? HealthStatus.ok
        : crank >= limit
            ? HealthStatus.warn
            : HealthStatus.bad;
    items.add(HealthItem(
      title: 'Пуск: просадка АКБ',
      value: '${_f(crank, 2)} В',
      status: st,
      norm: 'не ниже ${_f(limit, 1)} В'
          '${h.crankCoolant == null ? '' : ' при ${_f(h.crankCoolant!)} °C'}',
      hint: switch (st) {
        HealthStatus.ok => null,
        HealthStatus.warn => 'АКБ на грани: зарядите и проверьте под нагрузкой, зимой может не завести',
        _ => 'АКБ не держит нагрузку стартера: проверка под нагрузкой / замена, клеммы и масса',
      },
      bar: HealthBar(min: 7, max: 11.5, okLo: limit + 0.3, okHi: 11.5, warnLo: limit, warnHi: 11.5, value: crank),
      penalty: switch (st) { HealthStatus.ok => 0, HealthStatus.warn => 5, _ => 10 },
    ));
  }

  final crankTrend = crankTrendItem(h.crankHistory);
  if (crankTrend != null) items.add(crankTrend);
  final park = parkItem(h.parkHistory);
  if (park != null) items.add(park);

  // --- Fuel trims
  final ltft = idle['ltft'] ?? v['ltft'];
  if (ltft != null) {
    final st = ltftBar.status(ltft);
    items.add(HealthItem(
      title: 'Долгосрочная коррекция (LTFT)',
      value: '${_signed(ltft)} %',
      status: st,
      norm: '±10 %',
      hint: _trimHint(ltft, st),
      bar: ltftBar.withValue(ltft),
      penalty: switch (st) { HealthStatus.ok => 0, HealthStatus.warn => 7, _ => 15 },
    ));
  }
  final stft = idle['stft'];
  if (stft != null) {
    final st = stftBar.status(stft);
    items.add(HealthItem(
      title: 'Краткосрочная коррекция (STFT)',
      value: '${_signed(stft)} %',
      status: st,
      norm: '±10 % на ХХ',
      hint: _trimHint(stft, st),
      bar: stftBar.withValue(stft),
      penalty: switch (st) { HealthStatus.ok => 0, HealthStatus.warn => 3, _ => 10 },
    ));
  }

  // --- Warm idle
  final idleRpm = idle['rpm'];
  if (idleRpm != null) {
    final st = idleRpmBar.status(idleRpm);
    items.add(HealthItem(
      title: 'Обороты ХХ',
      value: _f(idleRpm),
      status: st,
      norm: '750–850 (с кондиционером выше)',
      hint: switch (st) {
        HealthStatus.ok => null,
        _ when idleRpm > idleRpmBar.okHi => 'Высокие: подсос воздуха, грязный дроссель, кондиционер/нагрузка',
        _ => 'Низкие: грязный дроссель/РХХ, свечи, катушка',
      },
      bar: idleRpmBar.withValue(idleRpm),
      penalty: switch (st) { HealthStatus.ok => 0, HealthStatus.warn => 3, _ => 7 },
    ));
  }
  final sd = idle['rpmSd'];
  if (sd != null) {
    final st = idleSdBar.status(sd);
    items.add(HealthItem(
      title: 'Стабильность ХХ',
      value: '±${_f(sd)} об',
      status: st,
      norm: 'до ±40',
      hint: st == HealthStatus.ok ? null : 'Плавают обороты: свечи, катушка, пропуски, подсос, грязный дроссель',
      bar: idleSdBar.withValue(sd),
      penalty: st == HealthStatus.ok ? 0 : 5,
    ));
  }
  final map = idle['map'];
  if (map != null) {
    final st = idleMapBar.status(map);
    items.add(HealthItem(
      title: 'Давление во впуске (MAP) на ХХ',
      value: '${_f(map)} кПа',
      status: st,
      norm: '28–40 кПа',
      hint: switch (st) {
        HealthStatus.ok => null,
        _ when map > idleMapBar.okHi => 'Высокое: подсос воздуха, пропуски, позднее зажигание, неисправный ДАД',
        _ => 'Низкое: проверьте ДАД',
      },
      bar: idleMapBar.withValue(map),
      penalty: switch (st) { HealthStatus.ok => 0, HealthStatus.warn => 5, _ => 10 },
    ));
  }
  final load = idle['load'];
  if (load != null) {
    final st = loadBar.status(load);
    items.add(HealthItem(
      title: 'Нагрузка на ХХ',
      value: '${_f(load)} %',
      status: st,
      norm: '18–30 %',
      hint: st == HealthStatus.ok ? null : 'Повышенная: включены потребители, подсос воздуха, натяг ремней',
      bar: loadBar.withValue(load),
      penalty: st == HealthStatus.ok ? 0 : 3,
    ));
  }
  final timing = idle['timing'];
  if (timing != null) {
    final st = timingBar.status(timing);
    items.add(HealthItem(
      title: 'Угол зажигания на ХХ',
      value: '${_f(timing, 1)}°',
      status: st,
      norm: '5–15°',
      hint: st == HealthStatus.ok ? null : 'ЭБУ держит ХХ углом: подсос, грязный дроссель, датчик детонации',
      bar: timingBar.withValue(timing),
    ));
  }

  // --- Lambda / closed loop
  final fuelSys = v['fuelSys']?.toInt();
  if (fuelSys != null) {
    final (text, st, hint) = switch (fuelSys) {
      2 => ('Замкнутый', HealthStatus.ok, null),
      1 => ('Прогрев', HealthStatus.ok, 'Лямбда-зонд ещё не используется — мотор холодный'),
      4 => ('Разгон / торможение', HealthStatus.ok, null),
      8 => ('Отказ контура', HealthStatus.bad, 'ЭБУ не доверяет лямбда-зонду — проверьте датчик и проводку'),
      16 => ('Есть неисправность', HealthStatus.warn, 'Контур замкнут, но ЭБУ видит сбой датчика'),
      _ => ('Код $fuelSys', HealthStatus.unknown, null),
    };
    items.add(HealthItem(
      title: 'Топливный контур',
      value: text,
      status: st,
      norm: 'Замкнутый на прогретом',
      hint: hint,
      penalty: switch (st) { HealthStatus.bad => 10, HealthStatus.warn => 5, _ => 0 },
    ));
  }
  final perTen = h.o2PerTen;
  if (perTen != null && h.o2Min != null && h.o2Max != null) {
    final stuckLean = h.o2Max! < 0.45;
    final stuckRich = h.o2Min! > 0.45;
    final (st, hint) = switch (perTen) {
      _ when stuckLean => (HealthStatus.bad, 'Зонд всегда «бедно» (< 0.45 В): подсос воздуха или мёртвый датчик'),
      _ when stuckRich => (HealthStatus.bad, 'Зонд всегда «богато» (> 0.45 В): форсунки, давление топлива, датчик'),
      < 1 => (HealthStatus.warn, 'Вялый зонд: редко переключается, вероятно, старый'),
      _ => (HealthStatus.ok, null),
    };
    items.add(HealthItem(
      title: 'Лямбда-зонд',
      value: '${_f(perTen, 1)} / 10 с · ${_f(h.o2Min!, 2)}–${_f(h.o2Max!, 2)} В',
      status: st,
      norm: '0.1–0.9 В, регулярно переключается',
      hint: hint,
      penalty: switch (st) { HealthStatus.bad => 10, HealthStatus.warn => 5, _ => 0 },
    ));
  }

  final iat = v['iat'];
  if (iat != null) {
    final st = iat <= 60 ? HealthStatus.ok : (iat <= 75 ? HealthStatus.warn : HealthStatus.bad);
    items.add(HealthItem(
      title: 'Воздух на впуске',
      value: '${_f(iat)} °C',
      status: st,
      norm: 'улица + до 20 °C',
      hint: st == HealthStatus.ok ? null : 'Горячий воздух: долгий ХХ в жару, проверьте воздухозаборник',
    ));
  }

  // --- Personal norm: idle readings vs the remembered baseline
  if (h.baseline.isNotEmpty) {
    for (var i = 0; i < items.length; i++) {
      final key = _baselineKeyFor[items[i].title];
      final value = key == null ? null : idle[key];
      if (key == null || value == null) continue;
      items[i] = _withBaseline(items[i], key, value, h.baseline[key]);
    }
  }

  final penalty = items.fold<int>(0, (sum, i) => sum + i.penalty);
  return HealthReport(
    index: (100 - penalty).clamp(0, 100),
    items: items,
    idleReady: idle.isNotEmpty,
    connected: true,
  );
}

/// SAE J1979 PID 01, spark ignition. [packed] = B<<16 | C<<8 | D:
///  B bits 0-2: misfire / fuel system / components supported, bits 4-6: same, incomplete;
///  C bits 0-7: catalyst, heated catalyst, EVAP, secondary air, A/C, O2 sensor, O2 heater, EGR supported;
///  D bits 0-7: same, incomplete (1 = not ready).
List<({String name, bool ready})> decodeReadiness(int packed) {
  final b = (packed >> 16) & 0xFF;
  final c = (packed >> 8) & 0xFF;
  final d = packed & 0xFF;
  const continuous = ['пропуски зажигания', 'топливная система', 'компоненты'];
  const periodic = [
    'катализатор',
    'подогрев катализатора',
    'система EVAP',
    'вторичный воздух',
    'кондиционер',
    'лямбда-зонд',
    'подогрев лямбда-зонда',
    'EGR',
  ];
  return [
    for (var i = 0; i < 3; i++)
      if (b & (1 << i) != 0) (name: continuous[i], ready: b & (1 << (i + 4)) == 0),
    for (var i = 0; i < 8; i++)
      if (c & (1 << i) != 0) (name: periodic[i], ready: d & (1 << i) == 0),
  ];
}

/// Battery voltage under a 270 A load for 15 s must stay above this (repair manual, by battery temperature).
/// Coolant before the start stands in for the battery temperature (warm engine -> 20 °C row).
/// ELM measures on the OBD pin, ~0.2 V below the battery terminals -> limit − 0.2.
const _crankTable = [(-18.0, 8.2), (-12.0, 8.4), (-7.0, 8.6), (-1.0, 8.8), (4.0, 9.0), (10.0, 9.1), (16.0, 9.2), (20.0, 9.3)];

double crankLimitV(double? coolant) {
  final t = (coolant ?? 20).clamp(_crankTable.first.$1, _crankTable.last.$1);
  for (var i = 1; i < _crankTable.length; i++) {
    final (t1, v1) = _crankTable[i];
    if (t <= t1) {
      final (t0, v0) = _crankTable[i - 1];
      return v0 + (v1 - v0) * (t - t0) / (t1 - t0) - 0.2;
    }
  }
  return _crankTable.last.$2 - 0.2;
}

/// Health item title -> HealthData.idle key that has a personal baseline.
const _baselineKeyFor = {
  'Долгосрочная коррекция (LTFT)': 'ltft',
  'Краткосрочная коррекция (STFT)': 'stft',
  'Обороты ХХ': 'rpm',
  'Стабильность ХХ': 'rpmSd',
  'Давление во впуске (MAP) на ХХ': 'map',
  'Нагрузка на ХХ': 'load',
  'Угол зажигания на ХХ': 'timing',
};

/// Minimum σ per key, so a very steady baseline does not turn normal noise into alarms.
const _minSd = {'rpm': 15.0, 'rpmSd': 5.0, 'map': 1.5, 'stft': 2.0, 'ltft': 1.5, 'load': 2.0, 'timing': 1.5};

/// z = (x − μ) / max(σ, σ_min):  |z| ≤ 2 normal, ≤ 3 warning, > 3 bad.
/// The worse of the general norm and the personal one wins.
HealthItem _withBaseline(HealthItem item, String key, double value, (double, double)? base) {
  if (base == null) return item;
  final (mean, sd) = base;
  final z = (value - mean) / (sd < _minSd[key]! ? _minSd[key]! : sd);
  final personal = z.abs() <= 2
      ? HealthStatus.ok
      : z.abs() <= 3
          ? HealthStatus.warn
          : HealthStatus.bad;
  final digits = key == 'rpm' || key == 'rpmSd' || key == 'map' ? 0 : 1;
  final norm = '${item.norm} · ваша ${_f(mean, digits)}±${_f(2 * (sd < _minSd[key]! ? _minSd[key]! : sd), digits)}';
  final worse = personal.index > item.status.index && item.status != HealthStatus.unknown;
  if (!worse) {
    return HealthItem(
      title: item.title,
      value: item.value,
      status: item.status,
      norm: norm,
      hint: item.hint,
      bar: item.bar,
      penalty: item.penalty,
    );
  }
  return HealthItem(
    title: item.title,
    value: item.value,
    status: personal,
    norm: norm,
    hint: item.hint ??
        'Ушло от вашей нормы на ${_f(z.abs(), 1)}σ (${z > 0 ? 'выше' : 'ниже'}) — '
            'сравните с тем, что было после ТО',
    bar: item.bar,
    penalty: item.penalty + (personal == HealthStatus.bad ? 6 : 3),
  );
}

String? _trimHint(double trim, HealthStatus st) {
  if (st == HealthStatus.ok) return null;
  return trim > 0
      ? 'Смесь бедная (ЭБУ добавляет топливо): подсос воздуха, слабый бензонасос/фильтр, ДАД'
      : 'Смесь богатая (ЭБУ убирает топливо): подтекают форсунки, высокое давление топлива, лямбда-зонд';
}

/// Battery ageing: the cranking dip relative to its temperature norm, margin = U_min − crankLimitV(t),
/// so a cold morning does not look like a worn battery. drop = mean(first 3 margins) − mean(last 3).
/// Needs 6 starts over 14 days. drop >= 0.3 V: warn, >= 0.6 V: bad.
HealthItem? crankTrendItem(List<CrankPoint> history) {
  if (history.length < 6) return null;
  final days = history.last.ts.difference(history.first.ts).inDays;
  if (days < 14) return null;
  double margin(CrankPoint p) => p.volts - crankLimitV(p.coolant);
  double mean(Iterable<CrankPoint> ps) => ps.map(margin).reduce((a, b) => a + b) / ps.length;
  final drop = mean(history.take(3)) - mean(history.skip(history.length - 3));
  final st = drop >= 0.6
      ? HealthStatus.bad
      : drop >= 0.3
          ? HealthStatus.warn
          : HealthStatus.ok;
  return HealthItem(
    title: 'Пуск: тренд АКБ',
    value: drop <= 0.05 ? 'стабильно' : '−${_f(drop, 2)} В за $days дн.',
    status: st,
    norm: 'просадка при пуске не растёт (с поправкой на температуру)',
    hint: switch (st) {
      HealthStatus.ok => null,
      HealthStatus.warn => 'АКБ слабеет: проверьте под нагрузкой до холодов',
      _ => 'АКБ быстро теряет ёмкость: скоро может не завести, готовьте замену',
    },
    penalty: switch (st) { HealthStatus.ok => 0, HealthStatus.warn => 4, _ => 8 },
  );
}

/// Overnight: the voltage just before the start after a park of 6 h and more (surface charge gone,
/// ACC load ~−0.1 V). >= 12.3 V ok (~70 %), 12.1–12.3 warn, < 12.1 V bad (~40 %): a current leak while
/// parked or the battery is not charged by short trips.
HealthItem? parkItem(List<ParkPoint> history) {
  if (history.isEmpty) return null;
  final p = history.last;
  final st = p.volts >= 12.3
      ? HealthStatus.ok
      : p.volts >= 12.1
          ? HealthStatus.warn
          : HealthStatus.bad;
  final hours = p.hours >= 48 ? '${(p.hours / 24).round()} сут' : '${p.hours.round()} ч';
  return HealthItem(
    title: 'АКБ после стоянки',
    value: '${_f(p.volts, 2)} В',
    status: st,
    norm: 'не ниже 12.3 В после $hours стоянки',
    hint: switch (st) {
      HealthStatus.ok => null,
      _ => 'Утечка тока на стоянке (сигнализация, магнитола, свет) или АКБ не дозаряжается '
          'в коротких поездках: замерьте ток утечки (норма до 50 мА), зарядите АКБ',
    },
    penalty: switch (st) { HealthStatus.ok => 0, HealthStatus.warn => 4, _ => 8 },
  );
}
