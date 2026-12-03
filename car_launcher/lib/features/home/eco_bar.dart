import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/native_bridge.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/panel.dart';

/// Driving style for the last 20 min: red (high consumption) → amber → green (economical).
/// The value comes from EcoMonitor.kt and changes once a minute; the bar glides to it.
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
    final eco = obd.connected ? obd.eco : null;
    final score = eco?.score;
    final color = score == null ? AppColors.textTertiary : colorFor(score);

    final details = eco == null
        ? (obd.connected ? 'Мало данных — нужно проехать 2 км' : 'Нет связи с OBD')
        : [
            '${eco.l100.toStringAsFixed(1)} л/100 (норма ${eco.expected.toStringAsFixed(1)})',
            if (eco.harshAccel > 0) '${eco.harshAccel} резк. разгон.',
            if (eco.harshBrake > 0) '${eco.harshBrake} резк. торм.',
            if (eco.highRpmPct >= 3) '${eco.highRpmPct.round()} % > 3500 об',
          ].join(' · ');

    return Panel(
      padding: const EdgeInsets.fromLTRB(22, 16, 22, 16),
      glow: score != null && score < 40 ? AppColors.error : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            children: [
              const Text('СТИЛЬ ВОЖДЕНИЯ · 20 МИН', style: AppText.label),
              const Spacer(),
              AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 600),
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600, color: color),
                child: Text(score == null ? '—' : '${labelFor(score)}  ${score.round()}'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 18,
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: (score ?? 0) / 100),
              duration: const Duration(milliseconds: 1500),
              curve: Curves.easeInOutCubic,
              builder: (context, t, _) => CustomPaint(painter: _EcoBarPainter(t, active: score != null)),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            details,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 16, color: AppColors.textSecondary, fontFeatures: AppText.tabular),
          ),
        ],
      ),
    );
  }
}

/// Dim red→amber→green track; the filled part is bright up to [t] (0..1) with a glowing knob.
class _EcoBarPainter extends CustomPainter {
  _EcoBarPainter(this.t, {required this.active});

  final double t;
  final bool active;

  static const _gradient = LinearGradient(colors: [AppColors.error, AppColors.warning, AppColors.ok], stops: [0.15, 0.5, 0.85]);

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.height / 2;
    final track = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(r));
    final shader = _gradient.createShader(Offset.zero & size);

    canvas.drawRRect(track, Paint()..shader = shader..color = Colors.white.withValues(alpha: 0.18));
    canvas.drawRRect(track, Paint()..color = Colors.black.withValues(alpha: active ? 0.55 : 0.75));
    if (!active) return;

    final x = (t.clamp(0.0, 1.0) * size.width).clamp(r * 2, size.width);
    canvas
      ..save()
      ..clipRRect(RRect.fromLTRBR(0, 0, x, size.height, Radius.circular(r)))
      ..drawRRect(track, Paint()..shader = shader)
      ..restore();

    final knob = Offset(x - r, r);
    final c = Color.lerp(
      Color.lerp(AppColors.error, AppColors.warning, (t / 0.5).clamp(0.0, 1.0)),
      AppColors.ok,
      ((t - 0.5) / 0.35).clamp(0.0, 1.0),
    )!;
    canvas
      ..drawCircle(knob, r + 4, Paint()..color = c.withValues(alpha: 0.6)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8))
      ..drawCircle(knob, r - 2, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_EcoBarPainter old) => old.t != t || old.active != active;
}
