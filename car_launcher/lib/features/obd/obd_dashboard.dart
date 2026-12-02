import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config.dart';
import '../../core/platform/native_bridge.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/panel.dart';
import 'fuel.dart';
import 'obd_screen.dart';

/// Second page of the home PageView: big driving data from OBD.
class ObdDashboard extends ConsumerWidget {
  const ObdDashboard({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final obd = ref.watch(obdStateProvider).when(
          data: (v) => v,
          loading: () => ObdState.unknown,
          error: (_, __) => ObdState.unknown,
        );
    final gpsSpeed = ref.watch(speedProvider).when(
          data: (v) => v,
          loading: () => null,
          error: (_, __) => null,
        );
    final v = obd.connected ? obd.values : const <String, double>{};

    // OBD speed when connected, GPS otherwise
    final speed = v['speed'] ?? gpsSpeed;
    final gap = compact ? 16.0 : 20.0;

    final main = Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: Panel(child: _RpmGauge(rpm: v['rpm']))),
        SizedBox(width: gap),
        Expanded(
          flex: compact ? 3 : 4,
          child: Panel(child: _SpeedCenter(speed: speed, fromGps: v['speed'] == null && speed != null)),
        ),
        SizedBox(width: gap),
        Expanded(child: Panel(child: _CoolantGauge(temp: v['coolant']))),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!obd.connected) ...[
          _ObdStatusBar(state: obd),
          SizedBox(height: gap),
        ],
        Expanded(child: main),
        SizedBox(height: gap),
        SizedBox(height: compact ? 96 : 112, child: _MetricsRow(values: v, gap: gap)),
      ],
    );
  }
}

// ------------------------------------------------------------------ speed

class _SpeedCenter extends StatelessWidget {
  const _SpeedCenter({required this.speed, required this.fromGps});

  final double? speed;
  final bool fromGps;

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 420,
            child: Text(
              speed == null ? '—' : speed!.round().toString(),
              textAlign: TextAlign.center,
              style: AppText.display.copyWith(fontSize: 220, letterSpacing: -8),
            ),
          ),
          const SizedBox(height: 8),
          Text(fromGps ? 'КМ/Ч · GPS' : 'КМ/Ч', style: AppText.label.copyWith(fontSize: 20)),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------ rpm

class _RpmGauge extends StatelessWidget {
  const _RpmGauge({required this.rpm});

  static const _max = 7000.0;

  final double? rpm;

  @override
  Widget build(BuildContext context) {
    final value = rpm;
    final red = value != null && value >= AppConfig.redlineRpm;
    final color = red ? AppColors.error : AppColors.textPrimary;

    return _GaugeFrame(
      label: 'ОБОРОТЫ',
      painter: _ArcPainter(
        fraction: value == null ? 0 : (value / _max).clamp(0.0, 1.0),
        color: red ? AppColors.error : AppColors.accent,
        markFraction: AppConfig.redlineRpm / _max,
      ),
      // Rounded to 10 rpm: the last digit only flickers
      value: value == null ? '—' : _thousands((value / 10).round() * 10),
      valueColor: color,
      unit: 'об/мин',
    );
  }

  static String _thousands(int v) {
    final s = v.toString();
    return s.length > 3 ? '${s.substring(0, s.length - 3)} ${s.substring(s.length - 3)}' : s;
  }
}

// ------------------------------------------------------------------ coolant

class _CoolantGauge extends StatelessWidget {
  const _CoolantGauge({required this.temp});

  /// Gauge scale 40..120 °C.
  static const _min = 40.0;
  static const _max = 120.0;
  static const _cold = 60.0;
  static const _hot = 105.0;

  final double? temp;

  @override
  Widget build(BuildContext context) {
    final t = temp;
    final color = t == null
        ? AppColors.textSecondary
        : t < _cold
            ? AppColors.cold
            : t >= _hot
                ? AppColors.error
                : AppColors.textPrimary;
    final status = t == null
        ? ''
        : t < _cold
            ? 'прогрев'
            : t >= _hot
                ? 'ПЕРЕГРЕВ'
                : 'норма';

    return _GaugeFrame(
      label: 'ОЖ',
      painter: _ArcPainter(
        fraction: t == null ? 0 : ((t - _min) / (_max - _min)).clamp(0.0, 1.0),
        color: t == null || (t >= _cold && t < _hot) ? AppColors.ok : color,
        markFraction: (_hot - _min) / (_max - _min),
      ),
      value: t == null ? '—' : '${t.round()}°',
      valueColor: color,
      unit: status,
    );
  }
}

// ------------------------------------------------------------------ gauge frame

class _GaugeFrame extends StatelessWidget {
  const _GaugeFrame({
    required this.label,
    required this.painter,
    required this.value,
    required this.valueColor,
    required this.unit,
  });

  final String label;
  final CustomPainter painter;
  final String value;
  final Color valueColor;
  final String unit;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: AppText.label),
        Expanded(
          child: Center(
            child: AspectRatio(
              aspectRatio: 1,
              child: CustomPaint(
                painter: painter,
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(value, style: AppText.display.copyWith(fontSize: 64, color: valueColor)),
                        const SizedBox(height: 6),
                        Text(unit, style: AppText.label.copyWith(color: valueColor.withValues(alpha: 0.7))),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 270° arc, opening at the bottom. [markFraction] draws a small tick (redline / overheat).
class _ArcPainter extends CustomPainter {
  _ArcPainter({required this.fraction, required this.color, required this.markFraction});

  static const _start = math.pi * 0.75;
  static const _sweep = math.pi * 1.5;

  final double fraction;
  final Color color;
  final double markFraction;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.shortestSide * 0.06;
    final rect = Offset.zero & size;
    final arcRect = rect.deflate(stroke / 2 + 2);

    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..color = AppColors.surfaceHigh;
    canvas.drawArc(arcRect, _start, _sweep, false, track);

    if (fraction > 0) {
      final active = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..color = color;
      canvas.drawArc(arcRect, _start, _sweep * fraction, false, active);
    }

    // Tick at markFraction on the outer edge
    final angle = _start + _sweep * markFraction;
    final center = rect.center;
    final r = arcRect.width / 2;
    final dir = Offset(math.cos(angle), math.sin(angle));
    canvas.drawLine(
      center + dir * (r - stroke * 1.2),
      center + dir * (r + stroke * 0.6),
      Paint()
        ..color = AppColors.error
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_ArcPainter old) =>
      old.fraction != fraction || old.color != color || old.markFraction != markFraction;
}

// ------------------------------------------------------------------ bottom metrics

class _MetricsRow extends StatelessWidget {
  const _MetricsRow({required this.values, required this.gap});

  final Map<String, double> values;
  final double gap;

  @override
  Widget build(BuildContext context) {
    final v = values;
    final rpm = v['rpm'] ?? 0;
    final voltage = v['voltage'];
    final engineRunning = rpm > 400;
    // Running engine: < 13.0 V = alternator not charging. Off: < 12.0 V = weak battery. > 15 V = overcharge.
    final voltageBad = voltage != null &&
        (voltage > 15.0 || (engineRunning ? voltage < 13.0 : voltage < 12.0));

    final per100 = fuelPer100Km(v);
    final lph = fuelRateLph(v);
    final (fuelValue, fuelUnit) = per100 != null
        ? (per100.toStringAsFixed(1), 'л/100км')
        : lph != null
            ? (lph.toStringAsFixed(1), 'л/ч')
            : ('—', 'расход');

    final cells = [
      _Metric(
        label: 'АКБ',
        value: voltage == null ? '—' : voltage.toStringAsFixed(1),
        unit: 'В',
        color: voltageBad ? AppColors.error : AppColors.textPrimary,
      ),
      _Metric(label: 'РАСХОД', value: fuelValue, unit: fuelUnit),
      _Metric(
        label: 'ВПУСК',
        value: v['iat'] == null ? '—' : v['iat']!.round().toString(),
        unit: '°C',
      ),
      _Metric(
        label: 'ДРОССЕЛЬ',
        value: v['throttle'] == null ? '—' : v['throttle']!.round().toString(),
        unit: '%',
      ),
      _Metric(
        label: 'НАГРУЗКА',
        value: v['load'] == null ? '—' : v['load']!.round().toString(),
        unit: '%',
      ),
    ];

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < cells.length; i++) ...[
          if (i > 0) SizedBox(width: gap),
          Expanded(child: cells[i]),
        ],
      ],
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({
    required this.label,
    required this.value,
    required this.unit,
    this.color = AppColors.textPrimary,
  });

  final String label;
  final String value;
  final String unit;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Panel(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.label.copyWith(fontSize: 14)),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(value, style: AppText.display.copyWith(fontSize: 44, color: color, letterSpacing: -1)),
                const SizedBox(width: 6),
                Text(unit, style: const TextStyle(fontSize: 16, color: AppColors.textSecondary)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------ status

class _ObdStatusBar extends StatelessWidget {
  const _ObdStatusBar({required this.state});

  final ObdState state;

  @override
  Widget build(BuildContext context) {
    final busy = state.status == ObdStatus.connecting || state.status == ObdStatus.initializing;
    final text = [obdStatusText(state), if (state.error != null) state.error!].join(' · ');

    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ObdScreen())),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          child: Row(
            children: [
              if (busy)
                const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 3))
              else
                Icon(Icons.link_off_rounded, color: obdStatusColor(state), size: 24),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  'OBD: $text',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 18, color: AppColors.textSecondary),
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: AppColors.textSecondary),
            ],
          ),
        ),
      ),
    );
  }
}
