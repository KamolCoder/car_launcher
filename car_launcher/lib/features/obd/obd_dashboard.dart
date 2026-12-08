import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config.dart';
import '../../core/platform/native_bridge.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/arc_gauge.dart';
import '../../core/widgets/panel.dart';
import '../home/home_cards.dart';
import 'fuel.dart';
import 'gear.dart';
import 'obd_screen.dart';

/// "Авто" page of the home PageView: big gauges from OBD on top, [bottom] cards row below.
/// Speed panel corners: gear (top left), speed limit (top right), instant consumption (bottom left),
/// 0–100 timer (bottom right).
class ObdDashboard extends ConsumerWidget {
  const ObdDashboard({super.key, this.compact = false, required this.bottom});

  final bool compact;

  /// Cards under the gauges (car, weather, logbook).
  final Widget bottom;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final obd = ref.watch(obdStateProvider).when(
          data: (v) => v,
          loading: () => ObdState.unknown,
          error: (_, __) => ObdState.unknown,
        );
    final speed = ref.watch(currentSpeedProvider);
    final settings = ref.watch(carSettingsProvider).when(
          data: (s) => s,
          loading: () => null,
          error: (_, __) => null,
        );
    final v = obd.connected ? obd.values : const <String, double>{};
    final gap = compact ? 14.0 : 20.0;
    final gear = currentGear(v);

    final main = Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: Panel(child: _RpmGauge(rpm: v['rpm']))),
        SizedBox(width: gap),
        Expanded(
          flex: compact ? 3 : 4,
          child: Panel(
            child: Stack(
              children: [
                Center(child: _SpeedCenter(speed: speed.kmh, fromGps: speed.fromGps)),
                Positioned(left: 0, top: 0, child: _GearBadge(gear: gear, upshift: shouldUpshift(v, gear))),
                Positioned(left: 0, bottom: 0, child: _Corner(label: 'РАСХОД', value: _fuelText(v))),
                Positioned(right: 0, bottom: 0, child: _AccelCorner(log: obd.log)),
                if (settings != null)
                  Positioned(
                    right: 0,
                    top: 0,
                    child: _LimitToggle(
                      settings: settings,
                      onTap: () async {
                        await LogApi.setSetting('limitMode', settings.limitMode == 'city' ? 'highway' : 'city');
                        ref.invalidate(carSettingsProvider);
                      },
                    ),
                  ),
              ],
            ),
          ),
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
        SizedBox(height: compact ? 124 : 150, child: bottom),
      ],
    );
  }

  /// Instant consumption: L/100 km while moving, L/h when standing.
  static String _fuelText(Map<String, double> v) {
    final per100 = fuelPer100Km(v);
    if (per100 != null) return '${per100.toStringAsFixed(1)} л/100';
    final lph = fuelRateLph(v);
    return lph == null ? '—' : '${lph.toStringAsFixed(1)} л/ч';
  }
}

/// Small caption + value in a corner of the speed panel.
class _Corner extends StatelessWidget {
  const _Corner({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: AppText.label.copyWith(fontSize: 12)),
        const SizedBox(height: 2),
        Text(value, style: const TextStyle(fontSize: 22, color: AppColors.textPrimary, fontFeatures: AppText.tabular)),
      ],
    );
  }
}

/// 0–100 km/h timer: armed at standstill, counts while running, otherwise the last result.
class _AccelCorner extends StatelessWidget {
  const _AccelCorner({required this.log});

  final LiveLog log;

  @override
  Widget build(BuildContext context) {
    final running = log.accelState == 'running';
    final t = running ? log.accelElapsed : log.accelLast;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(log.accelState == 'armed' ? '0–100 · ГОТОВ' : '0–100', style: AppText.label.copyWith(fontSize: 12)),
        const SizedBox(height: 2),
        Text(
          t == null ? '—' : '${t.toStringAsFixed(1)} с',
          style: TextStyle(
            fontSize: 22,
            color: running ? AppColors.accent : AppColors.textPrimary,
            fontFeatures: AppText.tabular,
          ),
        ),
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
            child: Center(
              child: AnimatedNumber(
                value: speed,
                style: AppText.display.copyWith(fontSize: 220, letterSpacing: -8),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(fromGps ? 'КМ/Ч · GPS' : 'КМ/Ч', style: AppText.label.copyWith(fontSize: 20)),
        ],
      ),
    );
  }
}

/// Current gear (5-speed MT) computed from rpm/speed, with an upshift arrow.
class _GearBadge extends StatelessWidget {
  const _GearBadge({required this.gear, required this.upshift});

  final int? gear;
  final bool upshift;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('ПЕРЕДАЧА', style: AppText.label),
        const SizedBox(height: 4),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              transitionBuilder: (child, a) => ScaleTransition(scale: a, child: FadeTransition(opacity: a, child: child)),
              child: Text(
                gear?.toString() ?? 'N',
                key: ValueKey(gear),
                style: AppText.display.copyWith(
                  fontSize: 64,
                  fontWeight: FontWeight.w300,
                  color: gear == null ? AppColors.textTertiary : AppColors.textPrimary,
                ),
              ),
            ),
            AnimatedOpacity(
              opacity: upshift ? 1 : 0,
              duration: const Duration(milliseconds: 250),
              child: const Icon(Icons.keyboard_double_arrow_up_rounded, size: 40, color: AppColors.ok),
            ),
          ],
        ),
      ],
    );
  }
}

/// Speed limit sign; tap switches city / highway.
class _LimitToggle extends StatelessWidget {
  const _LimitToggle({required this.settings, required this.onTap});

  final CarSettings settings;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final city = settings.limitMode == 'city';
    return GestureDetector(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(city ? 'ГОРОД' : 'ТРАССА', style: AppText.label),
          const SizedBox(height: 6),
          Container(
            width: 64,
            height: 64,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: AppColors.error.withValues(alpha: 0.8), width: 6),
            ),
            child: Text(
              '${settings.activeLimit}',
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
            ),
          ),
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
      fraction: value == null ? 0 : value / _max,
      arcColor: red ? AppColors.error : AppColors.accent,
      markFraction: AppConfig.redlineRpm / _max,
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
      fraction: t == null ? 0 : (t - _min) / (_max - _min),
      arcColor: t == null || (t >= _cold && t < _hot) ? AppColors.ok : color,
      markFraction: (_hot - _min) / (_max - _min),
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
    required this.fraction,
    required this.arcColor,
    required this.markFraction,
    required this.value,
    required this.valueColor,
    required this.unit,
  });

  final String label;
  final double fraction;
  final Color arcColor;
  final double markFraction;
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
              child: ArcGauge(
                fraction: fraction,
                color: arcColor,
                markFraction: markFraction,
                strokeFactor: 0.07,
                child: Padding(
                  padding: const EdgeInsets.all(30),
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

// ------------------------------------------------------------------ status

class _ObdStatusBar extends StatelessWidget {
  const _ObdStatusBar({required this.state});

  final ObdState state;

  @override
  Widget build(BuildContext context) {
    final busy = state.status == ObdStatus.connecting || state.status == ObdStatus.initializing;
    final text = [obdStatusText(state), if (state.error != null) state.error!].join(' · ');

    return Material(
      color: AppColors.glass,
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
