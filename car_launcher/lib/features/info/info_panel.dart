import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/native_bridge.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/panel.dart';

const _tabular = AppText.tabular;

/// Top bar: big thin time on the left, date + ignition/battery on the right.
class ClockHeader extends StatelessWidget {
  const ClockHeader({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: compact ? 72 : 96,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(child: ClockWidget(compact: compact)),
          const StatusIndicators(),
        ],
      ),
    );
  }
}

/// Big speed number for the home page (OBD if connected, GPS otherwise).
class SpeedPanel extends StatelessWidget {
  const SpeedPanel({super.key});

  @override
  Widget build(BuildContext context) => const Panel(child: Center(child: SpeedWidget()));
}

class ClockWidget extends StatefulWidget {
  const ClockWidget({super.key, this.compact = false});

  final bool compact;

  @override
  State<ClockWidget> createState() => _ClockWidgetState();
}

class _ClockWidgetState extends State<ClockWidget> {
  static const _weekdays = ['пн', 'вт', 'ср', 'чт', 'пт', 'сб', 'вс'];
  static const _months = [
    'января', 'февраля', 'марта', 'апреля', 'мая', 'июня',
    'июля', 'августа', 'сентября', 'октября', 'ноября', 'декабря',
  ];

  DateTime _now = DateTime.now();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _scheduleTick();
  }

  /// Tick exactly on the second boundary.
  void _scheduleTick() {
    final now = DateTime.now();
    _timer = Timer(Duration(milliseconds: 1000 - now.millisecond), () {
      if (!mounted) return;
      setState(() => _now = DateTime.now());
      _scheduleTick();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  static String _two(int v) => v.toString().padLeft(2, '0');

  @override
  Widget build(BuildContext context) {
    final compact = widget.compact;
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(
            '${_two(_now.hour)}:${_two(_now.minute)}',
            style: AppText.display.copyWith(fontSize: compact ? 72 : 96),
          ),
          SizedBox(width: compact ? 16 : 24),
          Text(
            '${_weekdays[_now.weekday - 1]}, ${_now.day} ${_months[_now.month - 1]}',
            style: TextStyle(fontSize: compact ? 20 : 24, color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }
}

class SpeedWidget extends ConsumerWidget {
  const SpeedWidget({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final obdSpeed = ref.watch(obdStateProvider).when(
          data: (s) => s.connected ? s.values['speed'] : null,
          loading: () => null,
          error: (_, __) => null,
        );
    final gpsSpeed = ref.watch(speedProvider).when(
          data: (kmh) => kmh,
          loading: () => null,
          error: (_, __) => null,
        );
    final kmh = obdSpeed ?? gpsSpeed;

    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            kmh == null ? '—' : kmh.round().toString(),
            style: AppText.display.copyWith(fontSize: 120, letterSpacing: -4),
          ),
          const SizedBox(height: 8),
          Text('КМ/Ч', style: AppText.label.copyWith(fontSize: 18)),
        ],
      ),
    );
  }
}

/// Ignition state + battery percent (top-right corner of the speed panel).
class StatusIndicators extends ConsumerWidget {
  const StatusIndicators({super.key});

  static const _lowBattery = 20;

  static IconData _batteryIcon(int level, bool charging) {
    if (charging) return Icons.battery_charging_full_rounded;
    if (level >= 90) return Icons.battery_full_rounded;
    if (level >= 75) return Icons.battery_6_bar_rounded;
    if (level >= 60) return Icons.battery_5_bar_rounded;
    if (level >= 45) return Icons.battery_4_bar_rounded;
    if (level >= 30) return Icons.battery_3_bar_rounded;
    if (level >= _lowBattery) return Icons.battery_2_bar_rounded;
    return Icons.battery_alert_rounded;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(carStatusProvider).when(
          data: (v) => v,
          loading: () => CarStatus.unknown,
          error: (_, __) => CarStatus.unknown,
        );
    final on = status.ignitionOn;
    final ignitionColor = on ? AppColors.ok : AppColors.textSecondary;

    final level = status.batteryLevel;
    final batteryColor = level >= 0 && level < _lowBattery && !status.charging
        ? AppColors.error
        : (status.charging ? AppColors.ok : AppColors.textSecondary);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(on ? Icons.bolt_rounded : Icons.local_parking_rounded, color: ignitionColor, size: 24),
        const SizedBox(width: 6),
        Text(on ? 'Зажигание' : 'Парковка', style: TextStyle(fontSize: 18, color: ignitionColor)),
        if (level >= 0) ...[
          const SizedBox(width: 16),
          Icon(_batteryIcon(level, status.charging), color: batteryColor, size: 24),
          const SizedBox(width: 4),
          Text(
            '$level%',
            style: TextStyle(fontSize: 18, color: batteryColor, fontFeatures: _tabular),
          ),
        ],
      ],
    );
  }
}
