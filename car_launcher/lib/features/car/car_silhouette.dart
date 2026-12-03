import 'package:flutter/material.dart';

/// Chevrolet Spark (white), photo processed by tool/car_art/photo.py (PNG 1920 × 1120 = design box 960 × 560 at 2×).
/// [color] = car state: tints the floor glow and the headlight glow drawn over the picture.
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

/// Floor shadow + glow (behind the picture) or headlight glow (in front), in design coordinates.
class _CarOverlayPainter extends CustomPainter {
  _CarOverlayPainter(this.color, {required this.floor});

  static const designWidth = 960.0;
  static const designHeight = 560.0;

  /// Headlight lenses in the photo (design coordinates) and glow radius.
  static const _headlights = [(Offset(348, 262), 26.0), (Offset(58, 270), 12.0)];

  final Color color;
  final bool floor;

  static void _ellipse(Canvas canvas, Offset c, double rx, double ry, List<Color> colors) {
    canvas
      ..save()
      ..translate(c.dx, c.dy)
      ..scale(1, ry / rx)
      ..drawCircle(
        Offset.zero,
        rx,
        Paint()..shader = RadialGradient(colors: colors).createShader(Rect.fromCircle(center: Offset.zero, radius: rx)),
      )
      ..restore();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / designWidth;
    canvas
      ..save()
      ..scale(scale);
    if (floor) {
      // Soft state-colored glow on the floor, then a dark contact shadow under the car.
      _ellipse(canvas, const Offset(485, 500), 470, 44, [color.withValues(alpha: 0.42), color.withValues(alpha: 0)]);
      _ellipse(canvas, const Offset(470, 492), 400, 22, [Colors.black.withValues(alpha: 0.55), Colors.black.withValues(alpha: 0)]);
    } else {
      for (final (c, r) in _headlights) {
        canvas.drawCircle(
          c,
          r,
          Paint()
            ..blendMode = BlendMode.plus
            ..shader = RadialGradient(colors: [color.withValues(alpha: 0.55), color.withValues(alpha: 0)])
                .createShader(Rect.fromCircle(center: c, radius: r)),
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CarOverlayPainter old) => old.color != color;
}
