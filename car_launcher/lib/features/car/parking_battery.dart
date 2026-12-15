import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/platform/native_bridge.dart';
import '../../core/theme.dart';
import '../../core/widgets/panel.dart';

Color batteryLevelColor(BatteryLevel level) => switch (level) {
      BatteryLevel.normal => AppColors.ok,
      BatteryLevel.warning => AppColors.warning,
      BatteryLevel.critical => AppColors.error,
    };

/// "12,34" (Russian decimal comma).
String formatVolts(double v) => v.toStringAsFixed(2).replaceAll('.', ',');

/// "1 ч 20 мин" / "35 мин" / "< 1 мин".
String formatMinutesLeft(double min) {
  final m = min.round();
  if (m < 1) return '< 1 мин';
  return m >= 60 ? '${m ~/ 60} ч ${m % 60} мин' : '$m мин';
}

/// Engine stopped with the head unit on: voltage, ≈ charge, discharge rate, time to the critical level,
/// and the voltage curve of the last 3 hours (CarDb.battery_log).
class ParkingBatteryCard extends StatefulWidget {
  const ParkingBatteryCard({super.key, required this.battery, this.playing = false});

  final ParkingBattery battery;
  final bool playing;

  @override
  State<ParkingBatteryCard> createState() => _ParkingBatteryCardState();
}

class _ParkingBatteryCardState extends State<ParkingBatteryCard> {
  List<BatteryLogPoint> _points = const [];
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final points = await LogApi.batteryHistory(3);
      if (mounted) setState(() => _points = points);
    } catch (_) {
      // history is optional
    }
  }

  @override
  Widget build(BuildContext context) {
    final b = widget.battery;
    final color = batteryLevelColor(b.level);
    final v = b.voltage;
    final title = switch (b.level) {
      BatteryLevel.critical => 'АКБ почти разряжен',
      BatteryLevel.warning => 'АКБ разряжается',
      BatteryLevel.normal => 'АКБ на стоянке',
    };
    final rate = b.rate;
    final left = b.minutesLeft;
    final lines = <String>[
      if (rate != null && rate > 0)
        'Падение ${rate.toStringAsFixed(2).replaceAll('.', ',')} В/ч${b.rateLive ? '' : ' (по прошлым стоянкам)'}',
      if (left != null) 'До ${formatVolts(b.critV)} В ≈ ${formatMinutesLeft(left)}',
      if (left == null && rate == null) 'Прогноз появится через 5 мин стоянки',
      if (b.parkedMin != null) 'Мотор заглушён ${formatMinutesLeft(b.parkedMin!)}',
    ];

    return Panel(
      glow: b.level == BatteryLevel.normal ? null : color,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      child: Row(
        children: [
          Icon(
            b.level == BatteryLevel.normal ? Icons.battery_std_rounded : Icons.battery_alert_rounded,
            color: color,
            size: 40,
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: color)),
                const SizedBox(height: 2),
                Text(
                  v == null ? '—' : '${formatVolts(v)} В${b.percent == null ? '' : ' · ≈${b.percent} %'}',
                  style: const TextStyle(fontSize: 26, fontFeatures: AppText.tabular),
                ),
                for (final l in lines)
                  Text(l, style: const TextStyle(fontSize: 14, color: AppColors.textSecondary, height: 1.3)),
              ],
            ),
          ),
          if (_points.length >= 2) ...[
            const SizedBox(width: 12),
            Expanded(
              flex: 2,
              child: SizedBox(
                height: 80,
                child: CustomPaint(painter: _VoltCurve(_points, warnV: b.warnV, critV: b.critV)),
              ),
            ),
          ],
          if (widget.playing && b.level != BatteryLevel.normal) ...[
            const SizedBox(width: 12),
            FilledButton.tonalIcon(
              onPressed: NativeBridge.pause,
              icon: const Icon(Icons.music_off_rounded),
              label: const Text('Выключить музыку', style: TextStyle(fontSize: 16)),
            ),
          ],
        ],
      ),
    );
  }
}

/// Voltage line with the warning / critical thresholds as dashed-looking thin lines.
class _VoltCurve extends CustomPainter {
  _VoltCurve(this.points, {required this.warnV, required this.critV});

  final List<BatteryLogPoint> points;
  final double warnV;
  final double critV;

  @override
  void paint(Canvas canvas, Size size) {
    var lo = critV - 0.2;
    var hi = warnV + 0.5;
    for (final p in points) {
      if (p.volt < lo) lo = p.volt;
      if (p.volt > hi) hi = p.volt;
    }
    final t0 = points.first.ts.millisecondsSinceEpoch.toDouble();
    final t1 = points.last.ts.millisecondsSinceEpoch.toDouble();
    final span = (t1 - t0) <= 0 ? 1.0 : t1 - t0;
    double y(double v) => size.height - (v - lo) / (hi - lo) * size.height;

    final guide = Paint()
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    canvas.drawLine(Offset(0, y(warnV)), Offset(size.width, y(warnV)), guide..color = AppColors.warning.withValues(alpha: 0.5));
    canvas.drawLine(Offset(0, y(critV)), Offset(size.width, y(critV)), guide..color = AppColors.error.withValues(alpha: 0.5));

    final path = Path();
    for (var i = 0; i < points.length; i++) {
      final p = points[i];
      final x = (p.ts.millisecondsSinceEpoch - t0) / span * size.width;
      if (i == 0) {
        path.moveTo(x, y(p.volt));
      } else {
        path.lineTo(x, y(p.volt));
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = AppColors.accent
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(_VoltCurve old) => old.points != points || old.warnV != warnV || old.critV != critV;
}
