import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/native_bridge.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../car/parking_battery.dart';
import '../weather/weather.dart';
import '../weather/weather_icon.dart';
import 'quick_strip.dart';

/// Top bar: big thin clock + date on the left; weather, tablet battery, ignition and OBD on the right.
/// With [quickStrip] the home chips (prayer, mosque, low fuel) sit between them, so they need no row
/// of their own; in split screen the date then gives way to the chips.
class StatusBar extends StatelessWidget {
  const StatusBar({super.key, this.compact = false, this.quickStrip = false});

  final bool compact;
  final bool quickStrip;

  @override
  Widget build(BuildContext context) {
    if (!quickStrip) {
      return SizedBox(
        height: compact ? 60 : 76,
        child: Row(
          children: [
            Expanded(child: ClockWidget(compact: compact)),
            const _StatusIcons(),
          ],
        ),
      );
    }
    final gap = compact ? 12.0 : 20.0;
    return SizedBox(
      height: compact ? 60 : 76,
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          children: [
            // The clock keeps its natural width, but scales down rather than leave the chips no room
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: constraints.maxWidth * (compact ? 0.3 : 0.4)),
              child: ClockWidget(compact: compact, showDate: !compact),
            ),
            SizedBox(width: gap),
            Expanded(child: QuickStrip(compact: compact)),
            SizedBox(width: gap),
            const _StatusIcons(),
          ],
        ),
      ),
    );
  }
}

class ClockWidget extends StatefulWidget {
  const ClockWidget({super.key, this.compact = false, this.showDate = true});

  final bool compact;
  final bool showDate;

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
            style: AppText.display.copyWith(fontSize: compact ? 56 : 72),
          ),
          if (widget.showDate) ...[
            SizedBox(width: compact ? 14 : 20),
            Text(
              '${_weekdays[_now.weekday - 1]}, ${_now.day} ${_months[_now.month - 1]}'.toUpperCase(),
              style: AppText.label.copyWith(fontSize: compact ? 15 : 17),
            ),
          ],
        ],
      ),
    );
  }
}

class _StatusIcons extends ConsumerWidget {
  const _StatusIcons();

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
    final obd = ref.watch(obdStateProvider).when(
          data: (v) => v,
          loading: () => ObdState.unknown,
          error: (_, __) => ObdState.unknown,
        );
    final weather = ref.watch(weatherProvider).when(
          data: (w) => w,
          loading: () => null,
          error: (_, __) => null,
        );

    final level = status.batteryLevel;
    final batteryColor = level >= 0 && level < _lowBattery && !status.charging
        ? AppColors.error
        : AppColors.textSecondary;
    final obdColor = switch (obd.status) {
      ObdStatus.connected => AppColors.ok,
      ObdStatus.voltageOnly => AppColors.accent,
      ObdStatus.connecting || ObdStatus.initializing => AppColors.warning,
      ObdStatus.error => AppColors.error,
      _ => AppColors.textTertiary,
    };

    // Engine coolant: blue while cold (< 70 °C), amber from 101, red from 105 °C (overheating).
    final coolant = obd.connected ? obd.values['coolant'] : null;
    final coolantColor = coolant == null
        ? AppColors.textSecondary
        : coolant >= 105
            ? AppColors.error
            : coolant >= 101
                ? AppColors.warning
                : coolant < 70
                    ? AppColors.cold
                    : AppColors.textPrimary;

    final weatherIcon = weather == null ? null : weatherLook(weather.code, weather.isDay);
    const textStyle = TextStyle(fontSize: 18, color: AppColors.textSecondary, fontFeatures: AppText.tabular);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (weather != null && weatherIcon != null) ...[
          WeatherIcon(code: weather.code, isDay: weather.isDay, size: 28),
          const SizedBox(width: 6),
          Text(formatTemp(weather.temp), style: textStyle.copyWith(color: AppColors.textPrimary)),
          const SizedBox(width: 22),
        ],
        if (coolant != null) ...[
          Icon(Icons.thermostat_rounded, size: 32, color: coolantColor),
          const SizedBox(width: 2),
          Text(
            '${coolant.round()}°',
            style: textStyle.copyWith(fontSize: 26, color: coolantColor, fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: 22),
        ],
        if (status.accu.active) ...[
          _AccuChip(accu: status.accu),
          const SizedBox(width: 18),
        ],
        if (status.net.status != NetStatus.unknown) ...[
          _NetIcon(net: status.net),
          const SizedBox(width: 18),
        ],
        Icon(
          status.ignitionOn ? Icons.bolt_rounded : Icons.local_parking_rounded,
          size: 22,
          color: status.ignitionOn ? AppColors.accent : AppColors.textTertiary,
        ),
        const SizedBox(width: 18),
        if (level >= 0) ...[
          Icon(_batteryIcon(level, status.charging), color: batteryColor, size: 22),
          const SizedBox(width: 4),
          Text('$level%', style: textStyle.copyWith(color: batteryColor)),
          const SizedBox(width: 22),
        ],
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: obdColor,
            boxShadow: [
              if (obd.connected) BoxShadow(color: obdColor.withValues(alpha: 0.6), blurRadius: 8),
            ],
          ),
        ),
        const SizedBox(width: 8),
        const Text('OBD', style: AppText.label),
      ],
    );
  }
}

/// Internet: Wi-Fi (phone hotspot) or mobile; amber when connected but the internet is not reachable
/// (phone without mobile data / balance), dim when there is no network at all.
class _NetIcon extends StatelessWidget {
  const _NetIcon({required this.net});

  final NetState net;

  @override
  Widget build(BuildContext context) {
    final cellular = net.transport == 'cellular';
    final (icon, color, tip) = switch (net.status) {
      NetStatus.online => (
          cellular ? Icons.signal_cellular_alt_rounded : Icons.wifi_rounded,
          AppColors.textSecondary,
          'Интернет есть',
        ),
      NetStatus.noInternet => (
          cellular ? Icons.signal_cellular_connected_no_internet_4_bar_rounded : Icons.wifi_find_rounded,
          AppColors.warning,
          'Сеть есть, интернета нет',
        ),
      _ => (Icons.wifi_off_rounded, AppColors.textTertiary, 'Нет сети'),
    };
    return Tooltip(
      message: tip,
      child: Semantics(label: tip, child: Icon(icon, size: 22, color: color)),
    );
  }
}

/// Car battery draining with the engine off: voltage and time left, amber / red.
class _AccuChip extends StatelessWidget {
  const _AccuChip({required this.accu});

  final AccuAlert accu;

  @override
  Widget build(BuildContext context) {
    final color = accu.level >= 2 ? AppColors.error : AppColors.warning;
    final volt = accu.voltage;
    final minutes = accu.minutes;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.6)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.car_repair_rounded, size: 20, color: color),
          const SizedBox(width: 6),
          Text(
            [
              if (volt != null) '${volt.toStringAsFixed(1)} В',
              if (minutes != null) '~$minutes мин',
            ].join(' · '),
            style: TextStyle(fontSize: 16, color: color, fontWeight: FontWeight.w600, fontFeatures: AppText.tabular),
          ),
        ],
      ),
    );
  }
}
