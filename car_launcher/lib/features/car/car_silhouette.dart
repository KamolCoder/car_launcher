import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Chevrolet Spark (M300) three-quarter front view, traced from a reference photo.
/// White body, dark glass; [color] (car state) tints the headlight DRL, rim light and floor glow.
/// Design box: 960 × 590 units, scaled to fit.
class CarSilhouettePainter extends CustomPainter {
  CarSilhouettePainter({required this.color});

  static const designWidth = 960.0;
  static const designHeight = 590.0;
  static const aspectRatio = designWidth / designHeight;

  /// Top of the design box in path coordinates (paths were traced in a 960 × 620 crop).
  static const _top = 20.0;

  final Color color;

  static final _body = _svg('M 60 520 L 40 482 Q 22 430 28 360 Q 32 318 55 296 Q 110 256 190 238 L 345 132 Q 470 104 600 108 Q 780 110 868 138 Q 892 148 896 175 L 915 230 Q 942 300 948 380 L 950 405 Q 936 356 902 356 Q 864 360 853 420 L 850 452 L 570 492 Q 562 402 470 392 Q 402 398 394 505 L 390 536 Q 250 552 110 541 Q 72 533 60 520 Z');
  static final _front = _svg('M 60 520 L 40 482 Q 22 430 28 360 Q 32 318 55 296 Q 150 300 250 330 Q 300 345 330 360 L 395 505 L 390 536 Q 250 552 110 541 Q 72 533 60 520 Z');
  static final _hood = _svg('M 55 296 Q 110 256 190 238 L 480 248 Q 470 268 440 285 Q 300 300 250 330 Q 150 300 55 296 Z');
  static final _windshield = _svg('M 192 240 L 345 136 Q 470 116 596 118 Q 540 180 486 246 Q 330 242 192 240 Z');
  static final _sidewin = _svg('M 548 262 Q 575 190 608 128 Q 740 124 852 146 L 862 212 Q 700 240 600 270 Z');
  static final _bpillar = _svg('M 728 128 L 748 128 L 752 225 L 734 229 Z');
  static final _cpillar = _svg('M 838 144 L 852 146 L 862 212 L 846 214 Z');
  static final _mirrorBase = _svg('M 536 264 L 548 236 L 600 236 L 600 290 Z');
  static final _mirror = _svg('M 600 236 Q 640 226 676 240 Q 686 256 672 264 Q 630 268 604 266 Z');
  static final _grille = _svg('M 60 334 Q 150 340 244 350 L 240 366 Q 150 360 64 352 Z');
  static final _lowerGrille = _svg('M 48 380 Q 140 386 220 398 L 210 466 Q 130 462 56 455 Q 46 420 48 380 Z');
  static final _fog = _svg('M 272 498 Q 330 466 382 452 L 386 506 Q 330 520 300 522 Q 276 516 272 498 Z');
  static final _intake = _svg('M 62 474 Q 150 482 228 490 L 226 520 Q 150 518 70 506 Z');
  static final _headlight = _svg('M 250 402 Q 268 360 320 330 Q 390 300 474 276 Q 452 306 420 328 Q 360 372 300 394 Q 270 402 250 402 Z');
  static final _farLight = _svg('M 34 306 Q 44 300 52 302 Q 44 330 42 368 Q 34 360 32 340 Z');
  static final _tail = _svg('M 908 214 Q 922 222 926 250 L 920 262 Q 912 240 908 214 Z');
  static final _doorFront = _svg('M 568 290 L 574 484');
  static final _doorRear = _svg('M 742 232 L 748 452');
  static final _rearDoorEnd = _svg('M 858 216 Q 866 300 852 420');
  static final _charLine = _svg('M 470 262 Q 650 255 905 238');
  static final _sill = _svg('M 575 478 L 848 440');
  static final _hoodLine = _svg('M 120 300 Q 250 290 470 265');
  static final _fenderLine = _svg('M 330 360 Q 400 380 460 392');
  static final _antenna = _svg('M 466 124 L 520 32');

  /// Minimal SVG path parser: absolute M, L, Q, Z only (all the paths above use).
  static Path _svg(String d) {
    final t = d.split(' ');
    final path = Path();
    var i = 0;
    double n() => double.parse(t[i++]);
    while (i < t.length) {
      switch (t[i++]) {
        case 'M':
          path.moveTo(n(), n());
        case 'L':
          path.lineTo(n(), n());
        case 'Q':
          path.quadraticBezierTo(n(), n(), n(), n());
        case 'Z':
          path.close();
      }
    }
    return path;
  }

  static Paint _vertical(double y0, double y1, List<Color> colors, [List<double>? stops]) => Paint()
    ..shader = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: colors,
      stops: stops,
    ).createShader(Rect.fromLTRB(0, y0, designWidth, y1));

  @override
  void paint(Canvas canvas, Size size) {
    final scale = math.min(size.width / designWidth, size.height / designHeight);
    final dx = (size.width - designWidth * scale) / 2;
    final dy = (size.height - designHeight * scale) / 2;
    canvas
      ..save()
      ..translate(dx, dy)
      ..scale(scale)
      ..translate(0, -_top);
    final px = 1 / scale;

    _groundShadow(canvas);
    _wheel(canvas, const Offset(895, 442), 52, 74);

    // Body
    canvas
      ..drawPath(
        _body,
        _vertical(100, 550, const [Color(0xFFF4F7FA), Color(0xFFDFE5EB), Color(0xFF9AA5B1)], const [0, 0.45, 1]),
      )
      ..drawPath(_front, _vertical(290, 550, const [Color(0x1A788796), Color(0x593C4856)]))
      ..drawPath(_hood, _vertical(238, 330, const [Color(0xE6FFFFFF), Color(0x33FFFFFF)]));

    // Glass with reflection streaks
    final glass = _vertical(110, 290, const [Color(0xFF26323F), Color(0xFF0D141C), Color(0xFF05080C)], const [0, 0.6, 1]);
    canvas
      ..drawPath(_windshield, glass)
      ..drawPath(_sidewin, glass);
    _streak(canvas, _windshield, const [Offset(300, 130), Offset(380, 130), Offset(290, 250), Offset(210, 250)], 0.10);
    _streak(canvas, _windshield, const [Offset(410, 120), Offset(440, 120), Offset(350, 250), Offset(320, 250)], 0.05);
    _streak(canvas, _sidewin, const [Offset(640, 120), Offset(700, 120), Offset(640, 280), Offset(580, 280)], 0.07);

    canvas
      ..drawPath(_bpillar, Paint()..color = const Color(0xFFE6EBF0))
      ..drawPath(_cpillar, Paint()..color = const Color(0xFFD6DDE4))
      ..drawPath(_mirrorBase, Paint()..color = const Color(0xFF07090D))
      ..drawPath(_mirror, _vertical(226, 268, const [Colors.white, Color(0xFFB9C3CD)]));

    // Black trim: grilles, fog-lamp pockets, lower intake
    final black = Paint()..color = const Color(0xFF0A0D12);
    for (final p in [_grille, _lowerGrille, _fog, _intake]) {
      canvas.drawPath(p, black);
    }
    canvas.drawPath(
      _grille,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = const Color(0xCCDCE4EC),
    );
    canvas
      ..save()
      ..clipPath(_intake);
    final slat = Paint()
      ..strokeWidth = 3
      ..color = const Color(0xFFC9D1D9);
    for (final y in [484.0, 500.0]) {
      canvas.drawLine(Offset(55, y - 10), Offset(235, y), slat);
    }
    canvas.restore();
    _ellipse(canvas, const Offset(352, 488), 14, 10, -0.3, Paint()..color = const Color(0xFF2B333C));
    _bowtie(canvas);

    _drawHeadlight(canvas);
    _glow(canvas, _farLight, const Color(0xFFE9F1F8), color, 10);
    _glow(canvas, _tail, const Color(0xFFD0262C), const Color(0xFFFF3B30), 12);

    // Panel lines
    final seam = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round
      ..color = const Color(0x8C465260);
    for (final p in [_doorFront, _doorRear, _rearDoorEnd, _fenderLine]) {
      canvas.drawPath(p, seam);
    }
    final highlight = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round
      ..color = const Color(0xB3FFFFFF);
    canvas
      ..drawPath(_charLine, highlight)
      ..drawPath(_hoodLine, highlight)
      ..drawPath(_sill, seam..color = const Color(0x803C4652))
      ..drawRect(const Rect.fromLTWH(712, 292, 24, 5), Paint()..color = const Color(0x995A6470))
      ..drawRect(const Rect.fromLTWH(836, 272, 16, 5), Paint()..color = const Color(0x995A6470));

    // Antenna
    final mast = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 3
      ..color = const Color(0xFF14181E);
    canvas
      ..drawPath(_antenna, mast)
      ..drawLine(const Offset(462, 128), const Offset(474, 110), mast..strokeWidth = 7);

    _wheel(canvas, const Offset(482, 503), 78, 95);

    // Rim light in the state color
    canvas
      ..drawPath(
        _body,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5 * px
          ..color = color.withValues(alpha: 0.35)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 8 * px),
      )
      ..drawPath(
        _body,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4 * px
          ..color = color.withValues(alpha: 0.55),
      );

    canvas.restore();
  }

  void _groundShadow(Canvas canvas) {
    canvas
      ..save()
      ..translate(500, 545)
      ..scale(1, 0.12)
      ..drawCircle(
        Offset.zero,
        480,
        Paint()
          ..shader = const RadialGradient(colors: [Color(0xD9000000), Color(0x00000000)])
              .createShader(Rect.fromCircle(center: Offset.zero, radius: 480)),
      )
      ..restore()
      ..save()
      ..translate(500, 548)
      ..scale(1, 0.1)
      ..drawCircle(
        Offset.zero,
        520,
        Paint()
          ..shader = RadialGradient(colors: [color.withValues(alpha: 0.4), color.withValues(alpha: 0)])
              .createShader(Rect.fromCircle(center: Offset.zero, radius: 520)),
      )
      ..restore();
  }

  void _streak(Canvas canvas, Path clip, List<Offset> quad, double alpha) {
    canvas
      ..save()
      ..clipPath(clip)
      ..drawPath(Path()..addPolygon(quad, true), Paint()..color = Colors.white.withValues(alpha: alpha))
      ..restore();
  }

  void _ellipse(Canvas canvas, Offset c, double rx, double ry, double angle, Paint paint) {
    canvas
      ..save()
      ..translate(c.dx, c.dy)
      ..rotate(angle)
      ..drawOval(Rect.fromCenter(center: Offset.zero, width: rx * 2, height: ry * 2), paint)
      ..restore();
  }

  void _glow(Canvas canvas, Path path, Color fill, Color glow, double blur) {
    canvas
      ..drawPath(
        path,
        Paint()
          ..color = glow
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, blur / 2),
      )
      ..drawPath(path, Paint()..color = fill);
  }

  void _drawHeadlight(Canvas canvas) {
    _glow(canvas, _headlight, Colors.white, color, 18);
    canvas
      ..drawPath(_headlight, _vertical(276, 402, const [Colors.white, Color(0xFFAEB9C4)]))
      ..drawPath(
        _headlight,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = const Color(0xCC28323E),
      )
      ..save()
      ..clipPath(_headlight);
    const dark = Color(0xFF1A222C);
    _ellipse(canvas, const Offset(328, 368), 26, 18, -0.5, Paint()..color = dark);
    _ellipse(canvas, const Offset(328, 368), 14, 10, -0.5, Paint()..color = const Color(0xFFF2F6FA));
    _ellipse(canvas, const Offset(390, 322), 20, 14, -0.5, Paint()..color = dark);
    _ellipse(canvas, const Offset(418, 318), 16, 7, -0.45, Paint()..color = const Color(0xFFE8A33A));
    // DRL strip in the state color
    canvas
      ..drawPath(
        Path()
          ..moveTo(262, 398)
          ..quadraticBezierTo(360, 380, 468, 282)
          ..lineTo(472, 280)
          ..quadraticBezierTo(364, 386, 262, 401)
          ..close(),
        Paint()..color = color.withValues(alpha: 0.9),
      )
      ..restore();
  }

  void _bowtie(Canvas canvas) {
    final logo = Path()
      ..addPolygon(const [
        Offset(-28, -4), Offset(-8, -4), Offset(-6, -11), Offset(8, -11), Offset(6, -4), Offset(28, -2), //
        Offset(24, 8), Offset(6, 8), Offset(4, 15), Offset(-10, 15), Offset(-8, 8), Offset(-30, 6),
      ], true);
    canvas
      ..save()
      ..translate(124, 376)
      ..drawPath(logo, Paint()..color = const Color(0xFFD4A52C))
      ..drawPath(
        logo,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = const Color(0xFFE8ECF0),
      )
      ..restore();
  }

  /// Tire + 5 double-spoke alloy, drawn in a 100-unit circle squashed to rx × ry (perspective).
  void _wheel(Canvas canvas, Offset c, double rx, double ry) {
    const rimR = 66.0;
    canvas
      ..save()
      ..translate(c.dx, c.dy)
      ..scale(rx / 100, ry / 100)
      ..drawCircle(Offset.zero, 100, Paint()..color = const Color(0xFF05070B))
      ..drawCircle(Offset.zero, rimR, Paint()..color = const Color(0xFF1A2028));
    final alloy = Paint()
      ..shader = const RadialGradient(
        center: Alignment(-0.23, -0.3),
        colors: [Color(0xFFE9EEF3), Color(0xFF8B96A1)],
      ).createShader(Rect.fromCircle(center: Offset.zero, radius: rimR));
    final spoke = Path()
      ..addPolygon(const [Offset(-5, -12), Offset(5, -12), Offset(9, -rimR + 4), Offset(-9, -rimR + 4)], true);
    for (var i = 0; i < 5; i++) {
      final a = -math.pi / 2 + i * 2 * math.pi / 5;
      for (final s in const [-0.13, 0.13]) {
        canvas
          ..save()
          ..rotate(a + s)
          ..drawPath(spoke, alloy)
          ..restore();
      }
    }
    canvas
      ..drawCircle(
        Offset.zero,
        rimR - 3,
        Paint()
          ..shader = alloy.shader
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6,
      )
      ..drawCircle(Offset.zero, 14, Paint()..color = const Color(0xFFC9D1D9))
      ..drawCircle(Offset.zero, 6, Paint()..color = const Color(0xFF3A434D))
      ..restore();
  }

  @override
  bool shouldRepaint(CarSilhouettePainter old) => old.color != color;
}

/// The car with a soft glow on the floor. Color animates with the car state.
class CarSilhouette extends StatelessWidget {
  const CarSilhouette({super.key, required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: color),
      duration: const Duration(milliseconds: 800),
      builder: (context, c, _) => AspectRatio(
        aspectRatio: CarSilhouettePainter.aspectRatio,
        child: CustomPaint(painter: CarSilhouettePainter(color: c ?? color)),
      ),
    );
  }
}
