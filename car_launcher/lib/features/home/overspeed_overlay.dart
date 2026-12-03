import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../core/theme.dart';

/// Red pulsing glow around the screen edges + speed-limit sign while speed > limit + tolerance.
/// Sits on top of everything and ignores touches.
class OverspeedOverlay extends ConsumerStatefulWidget {
  const OverspeedOverlay({super.key});

  @override
  ConsumerState<OverspeedOverlay> createState() => _OverspeedOverlayState();
}

class _OverspeedOverlayState extends ConsumerState<OverspeedOverlay> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
  );

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final kmh = ref.watch(currentSpeedProvider).kmh;
    final settings = ref.watch(carSettingsProvider).when(
          data: (s) => s,
          loading: () => null,
          error: (_, __) => null,
        );
    final limit = settings?.activeLimit;
    final over = kmh != null && limit != null && kmh > limit + (settings?.tolerance ?? 0);

    if (over && !_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    } else if (!over && _pulse.isAnimating) {
      _pulse.stop();
    }

    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: over ? 1 : 0,
        duration: const Duration(milliseconds: 300),
        child: AnimatedBuilder(
          animation: _pulse,
          builder: (context, _) {
            final a = 0.35 + 0.45 * _pulse.value;
            return Stack(
              fit: StackFit.expand,
              children: [
                _edge(Alignment.topCenter, Alignment.bottomCenter, a, height: 90),
                _edge(Alignment.bottomCenter, Alignment.topCenter, a, height: 90),
                _edge(Alignment.centerLeft, Alignment.centerRight, a, width: 90),
                _edge(Alignment.centerRight, Alignment.centerLeft, a, width: 90),
                if (limit != null)
                  Align(
                    alignment: const Alignment(0, -0.92),
                    child: _LimitSign(limit: limit),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _edge(Alignment from, Alignment to, double alpha, {double? width, double? height}) {
    return Align(
      alignment: from,
      child: SizedBox(
        width: width ?? double.infinity,
        height: height ?? double.infinity,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: from,
              end: to,
              colors: [AppColors.error.withValues(alpha: alpha), AppColors.error.withValues(alpha: 0)],
            ),
          ),
        ),
      ),
    );
  }
}

/// Round road sign: white disc, red ring, black number.
class _LimitSign extends StatelessWidget {
  const _LimitSign({required this.limit});

  final int limit;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 84,
      height: 84,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white,
        border: Border.all(color: AppColors.error, width: 9),
        boxShadow: [BoxShadow(color: AppColors.error.withValues(alpha: 0.6), blurRadius: 24)],
      ),
      child: Text(
        '$limit',
        style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800, color: Colors.black, height: 1),
      ),
    );
  }
}
