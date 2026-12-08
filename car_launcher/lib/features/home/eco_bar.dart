import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config.dart';
import '../../core/platform/native_bridge.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/panel.dart';

/// Fuel left in the tank, L, and its source.
/// OBD PID 2F (fuel level %) when the ECU reports it: L = % · 35 / 100;
/// otherwise the logbook estimate (tank − computed liters since the last full refuel).
({double? liters, double? pct, bool fromSensor}) fuelLeft(Map<String, double> values, LiveLog log) {
  final pct = values['fuel'];
  if (pct != null) return (liters: pct * AppConfig.fuelTankL / 100, pct: pct, fromSensor: true);
  final l = log.fuelLeft;
  return (liters: l, pct: l == null ? null : l / AppConfig.fuelTankL * 100, fromSensor: false);
}

/// Driving style for the last 20 min. Big number: average L/100 km (EcoMonitor.kt, updated once a minute).
/// Tap: range on the remaining fuel at that consumption:
///   range_km = fuel_left_L / l100 · 100
class EcoBar extends ConsumerWidget {
  const EcoBar({super.key});

  static Color colorFor(double score) => score < 40
      ? AppColors.error
      : score < 70
          ? AppColors.warning
          : AppColors.ok;

  static String labelFor(double score) => score < 40
      ? 'Высокий расход'
      : score < 70
          ? 'Средне'
          : 'Экономично';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final obd = ref.watch(obdStateProvider).when(
          data: (v) => v,
          loading: () => ObdState.unknown,
          error: (_, __) => ObdState.unknown,
        );
    final settings = ref.watch(carSettingsProvider).when(
          data: (s) => s,
          loading: () => null,
          error: (_, __) => null,
        );
    final showRange = settings?.ecoView == 'range';
    final eco = obd.connected ? obd.eco : null;
    final score = eco?.score;
    final color = score == null ? AppColors.textTertiary : colorFor(score);

    Future<void> toggle() async {
      await LogApi.setSetting('ecoView', showRange ? 'l100' : 'range');
      ref.invalidate(carSettingsProvider);
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: toggle,
      child: Panel(
        padding: const EdgeInsets.fromLTRB(22, 12, 22, 12),
        glow: score != null && score < 40 ? AppColors.error : null,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 300),
          child: showRange
              ? _RangeView(key: const ValueKey('range'), obd: obd)
              : _ConsumptionView(key: const ValueKey('l100'), obd: obd, color: color),
        ),
      ),
    );
  }
}

/// "7.4 л/100" big, style label with a colored dot and details on the right.
class _ConsumptionView extends StatelessWidget {
  const _ConsumptionView({super.key, required this.obd, required this.color});

  final ObdState obd;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final eco = obd.connected ? obd.eco : null;
    final score = eco?.score;
    final details = eco == null
        ? (obd.connected ? 'Мало данных — нужно проехать 2 км' : 'Нет связи с OBD')
        : [
            'норма ${eco.expected.toStringAsFixed(1)}',
            if (eco.harshAccel > 0) '${eco.harshAccel} резк. разгон.',
            if (eco.harshBrake > 0) '${eco.harshBrake} резк. торм.',
            if (eco.highRpmPct >= 3) '${eco.highRpmPct.round()} % > 3500 об',
          ].join(' · ');

    return _TwoSided(
      big: eco == null ? '—' : eco.l100.toStringAsFixed(1),
      unit: 'л/100',
      bigColor: score == null ? AppColors.textPrimary : color,
      title: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 600),
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              boxShadow: [if (score != null) BoxShadow(color: color.withValues(alpha: 0.7), blurRadius: 8)],
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              score == null ? 'СТИЛЬ · 20 МИН' : '${labelFor(score)} · ${score.round()}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: color),
            ),
          ),
        ],
      ),
      subtitle: details,
    );
  }

  static String labelFor(double score) => EcoBar.labelFor(score);
}

/// "~310 км" big, liters and % of the tank on the right.
class _RangeView extends ConsumerWidget {
  const _RangeView({super.key, required this.obd});

  final ObdState obd;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final values = obd.connected ? obd.values : const <String, double>{};
    final log = ref.watch(liveLogProvider);
    final fuel = fuelLeft(values, log);
    final l100 = obd.connected ? obd.eco?.l100 : null;

    // Prefer the current 20-min consumption; fall back to the logbook range (average since full refuel).
    final liters = fuel.liters;
    final range = liters != null && l100 != null && l100 > 1 ? liters / l100 * 100 : log.range;
    final low = fuel.pct != null && fuel.pct! < 15;
    final color = low ? AppColors.warning : AppColors.textPrimary;

    final parts = [
      if (liters != null) '${liters.toStringAsFixed(liters < 10 ? 1 : 0)} л',
      if (fuel.pct != null) '${fuel.pct!.round()} %',
    ];
    final subtitle = liters == null
        ? 'Отметьте полную заправку в журнале'
        : l100 != null
            ? 'при ${l100.toStringAsFixed(1)} л/100 · ${fuel.fromSensor ? 'датчик' : 'по журналу'}'
            : 'средний расход с заправки · ${fuel.fromSensor ? 'датчик' : 'по журналу'}';

    return _TwoSided(
      big: range == null ? '—' : '~${range.round()}',
      unit: 'км',
      bigColor: color,
      title: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.local_gas_station_rounded, size: 20, color: low ? AppColors.warning : AppColors.textSecondary),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              parts.isEmpty ? 'ЗАПАС ХОДА' : parts.join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: low ? AppColors.warning : AppColors.textPrimary,
                fontFeatures: AppText.tabular,
              ),
            ),
          ),
        ],
      ),
      subtitle: subtitle,
      fuelPct: fuel.pct,
    );
  }
}

/// Compact layout: big value + unit on the left, title / subtitle on the right.
/// [fuelPct] draws a thin tank gauge under the title (range view).
class _TwoSided extends StatelessWidget {
  const _TwoSided({
    required this.big,
    required this.unit,
    required this.bigColor,
    required this.title,
    required this.subtitle,
    this.fuelPct,
  });

  final String big;
  final String unit;
  final Color bigColor;
  final Widget title;
  final String subtitle;
  final double? fuelPct;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(big, style: AppText.display.copyWith(fontSize: 46, fontWeight: FontWeight.w300, color: bigColor)),
            const SizedBox(width: 6),
            Text(unit, style: AppText.label),
          ],
        ),
        const SizedBox(width: 20),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              title,
              const SizedBox(height: 4),
              if (fuelPct != null) ...[
                SizedBox(
                  width: 120,
                  height: 4,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: (fuelPct! / 100).clamp(0.0, 1.0),
                      backgroundColor: Colors.white.withValues(alpha: 0.12),
                      color: fuelPct! < 15 ? AppColors.warning : AppColors.accent,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
              ],
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15, color: AppColors.textSecondary, fontFeatures: AppText.tabular),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
