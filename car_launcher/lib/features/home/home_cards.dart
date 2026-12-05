import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/native_bridge.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/arc_gauge.dart';
import '../../core/widgets/panel.dart';
import '../car/car_alert.dart';
import '../car/car_silhouette.dart';
import '../obd/gear.dart';
import '../obd/obd_screen.dart';

/// Number that glides to the new value instead of jumping.
class AnimatedNumber extends StatelessWidget {
  const AnimatedNumber({super.key, required this.value, required this.style, this.decimals = 0});

  final double? value;
  final TextStyle style;
  final int decimals;

  @override
  Widget build(BuildContext context) {
    final v = value;
    if (v == null) return Text('—', style: style);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: v),
      duration: const Duration(milliseconds: 400),
      curve: Curves.easeOutCubic,
      builder: (context, x, _) => Text(x.toStringAsFixed(decimals), style: style),
    );
  }
}

// ------------------------------------------------------------------ car card

/// Small car picture (glow and DRL tinted by the car state) with battery voltage and OBD link.
/// Tap: car health page.
class CarMiniCard extends ConsumerWidget {
  const CarMiniCard({super.key, this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final obd = ref.watch(obdStateProvider).when(
          data: (v) => v,
          loading: () => ObdState.unknown,
          error: (_, __) => ObdState.unknown,
        );
    final alert = carAlert(obd);
    final v = obd.connected ? obd.values : const <String, double>{};
    final voltage = v['voltage'];

    return GestureDetector(
      onTap: onTap,
      child: Panel(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
        glow: alert == CarAlert.normal ? null : alertColor(alert),
        child: Column(
          children: [
            Expanded(child: Center(child: CarSilhouette(color: alertColor(alert)))),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.battery_std_rounded, size: 16, color: voltageBad(v) ? AppColors.warning : AppColors.textSecondary),
                const SizedBox(width: 4),
                Text(
                  voltage == null ? '—' : '${voltage.toStringAsFixed(1)} В',
                  style: TextStyle(
                    fontSize: 15,
                    color: voltageBad(v) ? AppColors.warning : AppColors.textPrimary,
                    fontFeatures: AppText.tabular,
                  ),
                ),
                const SizedBox(width: 12),
                GestureDetector(
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ObdScreen())),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        obd.connected ? Icons.link_rounded : Icons.link_off_rounded,
                        size: 16,
                        color: obd.connected ? AppColors.ok : AppColors.textSecondary,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        obd.connected ? 'OBD' : obdStatusText(obd),
                        style: TextStyle(fontSize: 15, color: obd.connected ? AppColors.ok : AppColors.textSecondary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            ),
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ speed

class SpeedCard extends ConsumerWidget {
  const SpeedCard({super.key});

  /// Arc scale, km/h.
  static const _max = 180.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final speed = ref.watch(currentSpeedProvider);
    final values = ref.watch(obdValuesProvider);
    final rpm = values['rpm'];
    final gear = currentGear(values);
    final kmh = speed.kmh;
    final radar = ref.watch(radarProvider).when(
          data: (r) => r.next,
          loading: () => null,
          error: (_, __) => null,
        );
    final radarColor = radar == null ? null : RadarChip.colorFor(radar);

    return Panel(
      padding: const EdgeInsets.all(16),
      glow: radar != null && radar.alert && radar.over ? AppColors.error : null,
      child: Stack(
        children: [
          Positioned.fill(child: _speedGauge(kmh, speed.fromGps, rpm, gear, values, radar?.alert == true ? radarColor : null)),
          // Next camera ahead sits in the opening at the bottom of the arc
          if (radar != null)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Center(child: RadarChip(radar: radar)),
            ),
        ],
      ),
    );
  }

  Widget _speedGauge(double? kmh, bool fromGps, double? rpm, int? gear, Map<String, double> values, Color? arcColor) {
    return ArcGauge(
        fraction: (kmh ?? 0) / _max,
        color: arcColor ?? AppColors.accent,
        child: Padding(
          padding: const EdgeInsets.all(36),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedNumber(value: kmh, style: AppText.display.copyWith(fontSize: 110, letterSpacing: -4)),
                const SizedBox(height: 6),
                Text(fromGps ? 'КМ/Ч · GPS' : 'КМ/Ч', style: AppText.label),
                if (rpm != null) ...[
                  const SizedBox(height: 14),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        gear == null ? 'N' : '$gear',
                        style: TextStyle(
                          fontSize: 30,
                          fontWeight: FontWeight.w500,
                          color: gear == null ? AppColors.textTertiary : AppColors.textPrimary,
                        ),
                      ),
                      if (shouldUpshift(values, gear))
                        const Icon(Icons.keyboard_double_arrow_up_rounded, size: 28, color: AppColors.ok),
                      const SizedBox(width: 16),
                      Text(
                        '${((rpm / 10).round() * 10)} об/мин',
                        style: const TextStyle(fontSize: 16, color: AppColors.textSecondary, fontFeatures: AppText.tabular),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      );
  }
}

/// «Радар · 650 м · 70» with an arrow towards it; grows and glows inside the warning distance.
class RadarChip extends StatelessWidget {
  const RadarChip({super.key, required this.radar});

  final RadarNext radar;

  static Color colorFor(RadarNext r) => r.alert && r.over
      ? AppColors.error
      : r.alert && r.measuresSpeed
          ? AppColors.warning
          : AppColors.textSecondary;

  @override
  Widget build(BuildContext context) {
    final color = colorFor(radar);
    final big = radar.alert;
    final meters = radar.distance >= 1000
        ? '${(radar.distance / 1000).toStringAsFixed(1)} км'
        : '${(radar.distance / 10).round() * 10} м';
    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      padding: EdgeInsets.symmetric(horizontal: big ? 16 : 12, vertical: big ? 8 : 5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        color: big ? color.withValues(alpha: 0.16) : AppColors.glass,
        border: Border.all(color: big ? color.withValues(alpha: 0.7) : AppColors.glassBorder),
        boxShadow: [if (big) BoxShadow(color: color.withValues(alpha: 0.35), blurRadius: 16)],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(radar.measuresSpeed ? Icons.speed_rounded : Icons.photo_camera_rounded, size: big ? 22 : 18, color: color),
          const SizedBox(width: 8),
          Text(
            '${radar.kind} · $meters · ${radar.limit}',
            style: TextStyle(
              fontSize: big ? 18 : 15,
              fontWeight: big ? FontWeight.w600 : FontWeight.w400,
              color: big ? color : AppColors.textSecondary,
              fontFeatures: AppText.tabular,
            ),
          ),
          const SizedBox(width: 6),
          Transform.rotate(
            angle: radar.rel * 3.141592653589793 / 180,
            child: Icon(Icons.navigation_rounded, size: big ? 18 : 15, color: color),
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------ small widgets

/// Small widget card: caps label on top, big value, optional caption.
class InfoCard extends StatelessWidget {
  const InfoCard({
    super.key,
    required this.label,
    required this.icon,
    required this.child,
    this.caption,
    this.onTap,
    this.glow,
  });

  final String label;
  final IconData icon;
  final Widget child;
  final String? caption;
  final VoidCallback? onTap;
  final Color? glow;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Panel(
        glow: glow,
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 18, color: AppColors.textSecondary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.label),
                ),
              ],
            ),
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: child),
              ),
            ),
            if (caption != null)
              Text(
                caption!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14, color: AppColors.textSecondary),
              ),
          ],
        ),
      ),
    );
  }
}

/// Value + small unit on one baseline.
class ValueUnit extends StatelessWidget {
  const ValueUnit({super.key, required this.value, required this.unit, this.color = AppColors.textPrimary});

  final String value;
  final String unit;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(value, style: AppText.display.copyWith(fontSize: 48, color: color, letterSpacing: -1)),
        const SizedBox(width: 6),
        Text(unit, style: const TextStyle(fontSize: 17, color: AppColors.textSecondary)),
      ],
    );
  }
}

String formatKm(double km) {
  final r = km.round();
  final str = r.abs().toString();
  final buf = StringBuffer(r < 0 ? '−' : '');
  for (var i = 0; i < str.length; i++) {
    if (i > 0 && (str.length - i) % 3 == 0) buf.write(' ');
    buf.write(str[i]);
  }
  return buf.toString();
}

/// Today's distance + current trip.
class TodayCard extends ConsumerWidget {
  const TodayCard({super.key, this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final log = ref.watch(liveLogProvider);
    final trip = log.tripKm;
    final price = ref.watch(carSettingsProvider).when(
          data: (s) => s.fuelPrice,
          loading: () => 0.0,
          error: (_, __) => 0.0,
        );
    // Current trip cost = computed liters · last refuel price
    final liters = log.tripLiters;
    final cost = price > 0 && liters != null && liters > 0 ? liters * price : null;
    return InfoCard(
      label: 'СЕГОДНЯ',
      icon: Icons.route_rounded,
      onTap: onTap,
      caption: trip == null
          ? null
          : cost == null
              ? 'поездка ${trip.toStringAsFixed(1)} км'
              : 'поездка ${formatKm(cost)} сум',
      child: ValueUnit(value: log.todayKm == null ? '—' : log.todayKm!.toStringAsFixed(1), unit: 'км'),
    );
  }
}

/// Since the last refuel: km and range left.
class RefuelCard extends ConsumerWidget {
  const RefuelCard({super.key, this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final log = ref.watch(liveLogProvider);
    final km = log.sinceRefuelKm;
    final liters = log.sinceRefuelLiters;
    final range = log.range;
    final lowFuel = log.fuelLeft != null && log.fuelLeft! < 5;

    String? caption;
    if (range != null) {
      caption = 'запас хода ~${range.round()} км';
    } else if (km != null && liters != null && km > 5) {
      caption = '${(liters * 100 / km).toStringAsFixed(1)} л/100км';
    } else if (km == null) {
      caption = 'добавьте заправку';
    }

    return InfoCard(
      label: 'С ЗАПРАВКИ',
      icon: Icons.local_gas_station_rounded,
      onTap: onTap,
      glow: lowFuel ? AppColors.warning : null,
      caption: caption,
      child: ValueUnit(value: km == null ? '—' : formatKm(km), unit: 'км'),
    );
  }
}

/// Compact card: icon, small caption over the value. For secondary info that must not take space.
class InfoLine extends StatelessWidget {
  const InfoLine({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    this.color = AppColors.textPrimary,
    this.onTap,
    this.glow,
  });

  final IconData icon;
  final String label;
  final String value;
  final Color color;
  final VoidCallback? onTap;
  final Color? glow;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Panel(
        glow: glow,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Icon(icon, size: 22, color: AppColors.textSecondary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(label, maxLines: 1, style: AppText.label.copyWith(fontSize: 11)),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      value,
                      style: TextStyle(fontSize: 20, color: color, fontWeight: FontWeight.w500, fontFeatures: AppText.tabular),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Oil change countdown in one line: amber below 500 km, red when overdue.
class OilLine extends ConsumerWidget {
  const OilLine({super.key, this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final left = ref.watch(liveLogProvider).oilKmLeft;
    final color = left == null
        ? AppColors.textSecondary
        : left < 0
            ? AppColors.error
            : left < 500
                ? AppColors.warning
                : AppColors.textPrimary;
    return InfoLine(
      icon: Icons.oil_barrel_rounded,
      label: 'МАСЛО',
      value: left == null ? 'отметьте' : (left < 0 ? 'просрочено' : '${formatKm(left)} км'),
      color: color,
      glow: left != null && left < 500 ? color : null,
      onTap: onTap,
    );
  }
}

/// Odometer in one line.
class OdometerLine extends ConsumerWidget {
  const OdometerLine({super.key, this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final odo = ref.watch(liveLogProvider).odometer;
    return InfoLine(
      icon: Icons.speed_rounded,
      label: 'ПРОБЕГ',
      value: odo == null ? '—' : '${formatKm(odo)} км',
      onTap: onTap,
    );
  }
}
