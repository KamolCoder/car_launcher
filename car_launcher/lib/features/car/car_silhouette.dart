import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme.dart';

/// Stylized city-hatchback side view (front to the right), neon-outline style.
/// Drawn in a 1000 × 440 design box (Spark M300 proportions: short and tall) and scaled to fit.
class CarSilhouettePainter extends CustomPainter {
  CarSilhouettePainter({required this.color});

  static const designWidth = 1000.0;
  static const designHeight = 440.0;
  static const aspectRatio = designWidth / designHeight;

  static const _groundY = 420.0;
  static const _wheelR = 78.0;
  static const _wheelY = _groundY - _wheelR;
  static const _rearWheelX = 225.0;
  static const _frontWheelX = 760.0;

  final Color color;

  static Path _body() {
    return Path()
      ..moveTo(110, 382)
      ..lineTo(92, 362)
      ..quadraticBezierTo(84, 320, 88, 260) // rear bumper
      ..lineTo(102, 150) // hatch
      ..quadraticBezierTo(110, 96, 160, 86) // spoiler corner
      ..quadraticBezierTo(380, 66, 520, 74) // roof
      ..quadraticBezierTo(620, 110, 705, 212) // windshield
      ..quadraticBezierTo(800, 222, 880, 248) // hood
      ..quadraticBezierTo(930, 262, 935, 300) // nose
      ..lineTo(938, 350)
      ..quadraticBezierTo(936, 380, 905, 382) // front bumper
      ..lineTo(852, 382)
      ..arcToPoint(const Offset(668, 382), radius: const Radius.circular(100), largeArc: true, clockwise: false)
      ..lineTo(325, 382)
      ..arcToPoint(const Offset(125, 382), radius: const Radius.circular(108), largeArc: true, clockwise: false)
      ..close();
  }

  static List<Path> _windows() => [
        // rear quarter
        Path()
          ..moveTo(122, 200)
          ..lineTo(130, 140)
          ..quadraticBezierTo(138, 108, 175, 104)
          ..lineTo(265, 99)
          ..lineTo(262, 198)
          ..close(),
        // rear door
        Path()
          ..moveTo(282, 200)
          ..lineTo(286, 98)
          ..lineTo(452, 92)
          ..lineTo(452, 210)
          ..close(),
        // front door
        Path()
          ..moveTo(472, 211)
          ..lineTo(472, 91)
          ..lineTo(528, 88)
          ..quadraticBezierTo(575, 92, 605, 120)
          ..lineTo(690, 222)
          ..close(),
      ];

  @override
  void paint(Canvas canvas, Size size) {
    final scale = math.min(size.width / designWidth, size.height / designHeight);
    final dx = (size.width - designWidth * scale) / 2;
    final dy = (size.height - designHeight * scale) / 2;
    canvas
      ..save()
      ..translate(dx, dy)
      ..scale(scale);

    final px = 1 / scale; // one logical pixel in design units
    final body = _body();

    // Body fill: soft vertical gradient
    canvas.drawPath(
      body,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: 0.22), color.withValues(alpha: 0.03)],
        ).createShader(const Rect.fromLTWH(0, 70, designWidth, 320)),
    );

    // Neon outline: blurred glow + crisp line
    canvas
      ..drawPath(
        body,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 7 * px
          ..color = color.withValues(alpha: 0.45)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 8 * px),
      )
      ..drawPath(
        body,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2 * px
          ..strokeJoin = StrokeJoin.round
          ..color = color,
      );

    // Windows
    final windowFill = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0x26FFFFFF), Color(0x08FFFFFF)],
      ).createShader(const Rect.fromLTWH(0, 90, designWidth, 130));
    final windowStroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4 * px
      ..strokeJoin = StrokeJoin.round
      ..color = color.withValues(alpha: 0.6);
    for (final w in _windows()) {
      canvas
        ..drawPath(w, windowFill)
        ..drawPath(w, windowStroke);
    }

    // Door seams, handles, character line, mirror
    final detail = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4 * px
      ..strokeCap = StrokeCap.round
      ..color = color.withValues(alpha: 0.45);
    canvas
      ..drawLine(const Offset(273, 206), const Offset(276, 250), detail)
      ..drawLine(const Offset(462, 216), const Offset(464, 378), detail)
      ..drawLine(const Offset(694, 226), const Offset(698, 270), detail)
      ..drawLine(const Offset(410, 240), const Offset(440, 240), detail)
      ..drawLine(const Offset(620, 244), const Offset(650, 244), detail)
      ..drawPath(
        Path()
          ..moveTo(100, 266)
          ..quadraticBezierTo(520, 270, 930, 286),
        detail..color = color.withValues(alpha: 0.25),
      )
      ..drawPath(
        Path()
          ..moveTo(676, 196)
          ..lineTo(708, 192)
          ..lineTo(712, 214)
          ..lineTo(690, 218)
          ..close(),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6 * px
          ..color = color.withValues(alpha: 0.7),
      );

    // Headlight (white) and taillight (red) with glow
    final headlight = Path()
      ..moveTo(812, 230)
      ..lineTo(918, 252)
      ..quadraticBezierTo(930, 266, 916, 274)
      ..lineTo(832, 256)
      ..close();
    final taillight = Path()
      ..moveTo(94, 250)
      ..lineTo(104, 152)
      ..lineTo(118, 150)
      ..lineTo(110, 248)
      ..close();
    _glowShape(canvas, headlight, const Color(0xFFEAF6FF), px);
    _glowShape(canvas, taillight, AppColors.error, px);

    _wheel(canvas, const Offset(_rearWheelX, _wheelY), px);
    _wheel(canvas, const Offset(_frontWheelX, _wheelY), px);

    canvas.restore();
  }

  void _glowShape(Canvas canvas, Path path, Color c, double px) {
    canvas
      ..drawPath(
        path,
        Paint()
          ..color = c.withValues(alpha: 0.55)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 10 * px),
      )
      ..drawPath(path, Paint()..color = c.withValues(alpha: 0.9));
  }

  void _wheel(Canvas canvas, Offset center, double px) {
    canvas
      ..drawCircle(center, _wheelR, Paint()..color = const Color(0xFF05070C))
      ..drawCircle(
        center,
        _wheelR,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2 * px
          ..color = color.withValues(alpha: 0.55),
      )
      ..drawCircle(
        center,
        52,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2 * px
          ..color = color.withValues(alpha: 0.9),
      )
      ..drawCircle(center, 11, Paint()..color = color.withValues(alpha: 0.9));

    final spoke = Paint()
      ..strokeWidth = 3 * px
      ..strokeCap = StrokeCap.round
      ..color = color.withValues(alpha: 0.6);
    for (var i = 0; i < 5; i++) {
      final a = -math.pi / 2 + i * 2 * math.pi / 5;
      final dir = Offset(math.cos(a), math.sin(a));
      canvas.drawLine(center + dir * 15, center + dir * 48, spoke);
    }
  }

  @override
  bool shouldRepaint(CarSilhouettePainter old) => old.color != color;
}

/// Car on a glowing "pedestal" with a faded floor reflection. Color animates with the car state.
class CarSilhouette extends StatelessWidget {
  const CarSilhouette({super.key, required this.color});

  final Color color;

  /// Reflection height relative to the car.
  static const _reflection = 0.32;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: color),
      duration: const Duration(milliseconds: 800),
      builder: (context, c, _) {
        final paintColor = c ?? color;
        final car = CustomPaint(painter: CarSilhouettePainter(color: paintColor));

        return AspectRatio(
          aspectRatio: CarSilhouettePainter.aspectRatio / (1 + _reflection),
          child: LayoutBuilder(
            builder: (context, box) {
              final carHeight = box.maxHeight / (1 + _reflection);
              return Stack(
                clipBehavior: Clip.none,
                children: [
                  // Pedestal glow under the wheels
                  Positioned(
                    left: box.maxWidth * 0.02,
                    right: box.maxWidth * 0.02,
                    top: carHeight * 0.80,
                    height: carHeight * 0.36,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          radius: 0.5,
                          colors: [paintColor.withValues(alpha: 0.30), paintColor.withValues(alpha: 0)],
                        ),
                      ),
                    ),
                  ),
                  Positioned(left: 0, right: 0, top: 0, height: carHeight, child: car),
                  // Floor reflection: flipped, faded out downwards
                  Positioned(
                    left: 0,
                    right: 0,
                    top: carHeight * 0.95,
                    height: carHeight * _reflection,
                    child: ShaderMask(
                      shaderCallback: (rect) => const LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0x40FFFFFF), Color(0x00FFFFFF)],
                      ).createShader(rect),
                      blendMode: BlendMode.dstIn,
                      child: ClipRect(
                        child: OverflowBox(
                          alignment: Alignment.topCenter,
                          maxHeight: carHeight,
                          minHeight: carHeight,
                          child: Transform.flip(flipY: true, child: car),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}
