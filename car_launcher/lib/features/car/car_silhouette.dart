import 'package:flutter/material.dart';

/// Chevrolet Spark (white) rendered from tool/car_art (PNG, 1920 × 1180 = design box 960 × 590 at 2×).
/// [color] = car state: tints the floor glow and the headlight DRL strip drawn over the picture.
class CarSilhouette extends StatelessWidget {
  const CarSilhouette({super.key, required this.color});

  final Color color;

  static const aspectRatio = _CarOverlayPainter.designWidth / _CarOverlayPainter.designHeight;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: color),
      duration: const Duration(milliseconds: 800),
      builder: (context, c, _) {
        final tint = c ?? color;
        return AspectRatio(
          aspectRatio: aspectRatio,
          child: CustomPaint(
            painter: _CarOverlayPainter(tint, floor: true),
            foregroundPainter: _CarOverlayPainter(tint, floor: false),
            child: Image.asset(
              'assets/car/spark.png',
              fit: BoxFit.contain,
              filterQuality: FilterQuality.medium,
              gaplessPlayback: true,
            ),
          ),
        );
      },
    );
  }
}

/// Floor glow (behind the picture) or DRL strip (in front), in the picture's design coordinates.
class _CarOverlayPainter extends CustomPainter {
  _CarOverlayPainter(this.color, {required this.floor});

  static const designWidth = 960.0;
  static const designHeight = 590.0;

  /// Paths were traced in a 960 × 620 crop; the picture starts at y = 20.
  static const _top = 20.0;

  final Color color;
  final bool floor;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / designWidth;
    canvas
      ..save()
      ..scale(scale)
      ..translate(0, -_top);
    if (floor) {
      canvas
        ..save()
        ..translate(500, 560)
        ..scale(1, 0.09)
        ..drawCircle(
          Offset.zero,
          520,
          Paint()
            ..shader = RadialGradient(colors: [color.withValues(alpha: 0.45), color.withValues(alpha: 0)])
                .createShader(Rect.fromCircle(center: Offset.zero, radius: 520)),
        )
        ..restore();
    } else {
      // Along the lower edge of the right headlight
      final drl = Path()
        ..moveTo(254, 404)
        ..quadraticBezierTo(392, 374, 476, 278)
        ..lineTo(479, 284)
        ..quadraticBezierTo(398, 382, 258, 409)
        ..close();
      canvas
        ..drawPath(
          drl,
          Paint()
            ..color = color.withValues(alpha: 0.8)
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, 6 / scale),
        )
        ..drawPath(drl, Paint()..color = Color.lerp(color, Colors.white, 0.35)!);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CarOverlayPainter old) => old.color != color;
}
