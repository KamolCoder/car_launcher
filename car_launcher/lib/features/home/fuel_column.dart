import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/native_bridge.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import 'eco_bar.dart';

/// Classic home: narrow vertical fuel gauge at the right edge.
/// Level = OBD PID 2F, else the logbook estimate (see [fuelLeft]); liters = % · 35 / 100.
/// Colour: accent, amber below the low-fuel threshold (Settings → Главный экран), red below 10 %.
class FuelColumn extends ConsumerWidget {
  const FuelColumn({super.key, this.compact = false, this.onTap});

  final bool compact;
  final VoidCallback? onTap;

  static double widthFor(bool compact) => compact ? 48 : 60;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final obd = ref
        .watch(obdStateProvider)
        .when(
          data: (v) => v,
          loading: () => ObdState.unknown,
          error: (_, __) => ObdState.unknown,
        );
    final threshold = ref
        .watch(carSettingsProvider)
        .when(
          data: (s) => s.fuelLowPct,
          loading: () => 20,
          error: (_, __) => 20,
        );
    final fuel = fuelLeft(
      obd.connected ? obd.values : const {},
      ref.watch(liveLogProvider),
    );
    final pct = fuel.pct?.clamp(0.0, 100.0);
    final color = pct == null
        ? AppColors.textTertiary
        : pct < 10
        ? AppColors.error
        : pct < threshold
        ? AppColors.warning
        : AppColors.accent;
    final w = widthFor(compact);
    final barW = compact ? 18.0 : 22.0;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: w,
        padding: EdgeInsets.symmetric(vertical: compact ? 8 : 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(w / 2),
          border: Border.all(color: AppColors.glassBorder),
          gradient: const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [AppColors.glassHighlight, AppColors.glass],
          ),
        ),
        child: Column(
          children: [
            Icon(
              Icons.local_gas_station_rounded,
              size: compact ? 22 : 26,
              color: color,
            ),
            const SizedBox(height: 4),
            const Text(
              'F',
              style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 4),
            Expanded(
              child: Container(
                width: barW,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(barW / 2),
                  color: Colors.white.withValues(alpha: 0.08),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.12),
                  ),
                ),
                child: LayoutBuilder(
                  builder: (context, box) {
                    final h = box.maxHeight * (pct ?? 0) / 100;
                    return Stack(
                      alignment: Alignment.bottomCenter,
                      children: [
                        // Quarter marks
                        for (final q in const [0.25, 0.5, 0.75])
                          Positioned(
                            bottom: box.maxHeight * q,
                            left: 3,
                            right: 3,
                            child: Container(
                              height: 1,
                              color: Colors.white.withValues(alpha: 0.18),
                            ),
                          ),
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 600),
                          curve: Curves.easeOut,
                          height: h,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(barW / 2),
                            gradient: LinearGradient(
                              begin: Alignment.bottomCenter,
                              end: Alignment.topCenter,
                              colors: [color.withValues(alpha: 0.75), color],
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: color.withValues(alpha: 0.45),
                                blurRadius: 10,
                              ),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'E',
              style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 6),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                fuel.liters == null ? '—' : '${fuel.liters!.round()} л',
                style: TextStyle(
                  fontSize: compact ? 17 : 20,
                  fontWeight: FontWeight.w600,
                  color: pct == null
                      ? AppColors.textSecondary
                      : color == AppColors.accent
                      ? AppColors.textPrimary
                      : color,
                  fontFeatures: AppText.tabular,
                ),
              ),
            ),
            if (pct != null)
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  '${pct.round()} %',
                  style: TextStyle(
                    fontSize: compact ? 13 : 15,
                    color: AppColors.textSecondary,
                    fontFeatures: AppText.tabular,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
