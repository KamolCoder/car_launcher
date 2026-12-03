import 'package:flutter/material.dart';

import '../theme.dart';

/// Deep gradient + soft light spot (behind the car on the home page).
class AppBackground extends StatelessWidget {
  const AppBackground({super.key, required this.child, this.glowColor = AppColors.accent});

  final Widget child;
  final Color glowColor;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [AppColors.backgroundTop, AppColors.backgroundMid, AppColors.background],
          stops: [0, 0.55, 1],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Light spot changes color with the car state (cyan / amber / red)
          TweenAnimationBuilder<Color?>(
            tween: ColorTween(end: glowColor),
            duration: const Duration(milliseconds: 800),
            builder: (context, color, _) => DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(0.05, -0.05),
                  radius: 0.75,
                  colors: [
                    (color ?? glowColor).withValues(alpha: 0.16),
                    (color ?? glowColor).withValues(alpha: 0),
                  ],
                ),
              ),
            ),
          ),
          child,
        ],
      ),
    );
  }
}
