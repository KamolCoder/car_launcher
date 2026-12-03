import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme.dart';

/// 270° arc gauge (opening at the bottom) with a smooth value animation and a glowing active arc.
class ArcGauge extends StatelessWidget {
  const ArcGauge({
    super.key,
    required this.fraction,
    required this.color,
    this.markFraction,
    this.child,
    this.strokeFactor = 0.055,
  });

  /// 0..1
  final double fraction;
  final Color color;

  /// Small red tick (redline / overheat), 0..1.
  final double? markFraction;
  final Widget? child;
  final double strokeFactor;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(end: fraction.clamp(0.0, 1.0)),
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOutCubic,
      builder: (context, value, child) => TweenAnimationBuilder<Color?>(
        tween: ColorTween(end: color),
        duration: const Duration(milliseconds: 400),
        builder: (context, c, child) => CustomPaint(
          painter: ArcPainter(
            fraction: value,
            color: c ?? color,
            markFraction: markFraction,
            strokeFactor: strokeFactor,
          ),
          child: child,
        ),
        child: child,
      ),
      child: child,
    );
  }
}

class ArcPainter extends CustomPainter {
  ArcPainter({
    required this.fraction,
    required this.color,
    this.markFraction,
    this.strokeFactor = 0.055,
  });

  static const _start = math.pi * 0.75;
  static const _sweep = math.pi * 1.5;

  final double fraction;
  final Color color;
  final double? markFraction;
  final double strokeFactor;

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    final stroke = side * strokeFactor;
    final square = Rect.fromCenter(center: size.center(Offset.zero), width: side, height: side);
    final arcRect = square.deflate(stroke / 2 + 6);

    canvas.drawArc(
      arcRect,
      _start,
      _sweep,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..color = const Color(0x14FFFFFF),
    );

    if (fraction > 0.001) {
      final sweep = _sweep * fraction;
      // Glow under the active arc
      canvas.drawArc(
        arcRect,
        _start,
        sweep,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke * 1.6
          ..strokeCap = StrokeCap.round
          ..color = color.withValues(alpha: 0.35)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, stroke * 0.8),
      );
      canvas.drawArc(
        arcRect,
        _start,
        sweep,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..strokeCap = StrokeCap.round
          // Gradient in a frame rotated to the arc start, so angles stay within 0..2π
          ..shader = SweepGradient(
            endAngle: sweep,
            colors: [color.withValues(alpha: 0.35), color],
            transform: const GradientRotation(_start),
          ).createShader(arcRect),
      );
    }

    final mark = markFraction;
    if (mark != null) {
      final angle = _start + _sweep * mark;
      final center = arcRect.center;
      final r = arcRect.width / 2;
      final dir = Offset(math.cos(angle), math.sin(angle));
      canvas.drawLine(
        center + dir * (r - stroke * 1.1),
        center + dir * (r + stroke * 0.7),
        Paint()
          ..color = AppColors.error
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(ArcPainter old) =>
      old.fraction != fraction ||
      old.color != color ||
      old.markFraction != markFraction ||
      old.strokeFactor != strokeFactor;
}
