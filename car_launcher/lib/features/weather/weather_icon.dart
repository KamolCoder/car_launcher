import 'dart:math' as math;

import 'package:flutter/material.dart';

/// What to draw for a WMO weather code.
enum WeatherKind { clear, mostlyClear, partlyCloudy, overcast, fog, drizzle, rain, heavyRain, freezingRain, snow, heavySnow, thunder }

WeatherKind weatherKind(int code) => switch (code) {
      0 => WeatherKind.clear,
      1 => WeatherKind.mostlyClear,
      2 => WeatherKind.partlyCloudy,
      3 => WeatherKind.overcast,
      45 || 48 => WeatherKind.fog,
      51 || 53 || 55 || 56 || 57 => WeatherKind.drizzle,
      61 || 63 || 80 || 81 => WeatherKind.rain,
      65 || 82 => WeatherKind.heavyRain,
      66 || 67 => WeatherKind.freezingRain,
      71 || 73 || 77 || 85 => WeatherKind.snow,
      75 || 86 => WeatherKind.heavySnow,
      95 || 96 || 99 => WeatherKind.thunder,
      _ => WeatherKind.overcast,
    };

/// Colored weather icon drawn in code (sun, moon, clouds, rain, snow, lightning, fog).
class WeatherIcon extends StatelessWidget {
  const WeatherIcon({super.key, required this.code, required this.isDay, this.size = 48});

  final int code;
  final bool isDay;
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: size,
        child: CustomPaint(painter: _WeatherPainter(weatherKind(code), isDay)),
      );
}

class _WeatherPainter extends CustomPainter {
  _WeatherPainter(this.kind, this.isDay);

  final WeatherKind kind;
  final bool isDay;

  static const _sunLight = Color(0xFFFFE27A);
  static const _sunDeep = Color(0xFFFFA41C);
  static const _moonLight = Color(0xFFFFF4D6);
  static const _moonDeep = Color(0xFFE8D29A);
  static const _cloudTop = Color(0xFFF7F9FC);
  static const _cloudBottom = Color(0xFFBAC3D0);
  static const _darkTop = Color(0xFF9AA3B2);
  static const _darkBottom = Color(0xFF5D6676);
  static const _drop = Color(0xFF55B6FF);
  static const _flake = Color(0xFFE3F0FF);
  static const _bolt = Color(0xFFFFD23F);

  @override
  void paint(Canvas canvas, Size size) {
    // Everything is drawn in a 100 × 100 box
    canvas
      ..save()
      ..scale(size.width / 100);
    switch (kind) {
      case WeatherKind.clear:
        isDay ? _sun(canvas, const Offset(50, 50), 21) : _moon(canvas, const Offset(50, 50), 27);
      case WeatherKind.mostlyClear:
        isDay ? _sun(canvas, const Offset(42, 40), 19) : _moon(canvas, const Offset(42, 40), 22);
        _cloud(canvas, const Offset(22, 26), 0.62);
      case WeatherKind.partlyCloudy:
        isDay ? _sun(canvas, const Offset(36, 34), 17) : _moon(canvas, const Offset(36, 34), 20);
        _cloud(canvas, const Offset(6, 6), 0.9);
      case WeatherKind.overcast:
        _cloud(canvas, const Offset(14, -14), 0.7, dark: true);
        _cloud(canvas, const Offset(-2, 4), 0.95);
      case WeatherKind.fog:
        _cloud(canvas, const Offset(0, -12), 0.9);
        _fog(canvas);
      case WeatherKind.drizzle:
        _cloud(canvas, const Offset(0, -12), 0.9);
        _drops(canvas, 3, length: 7);
      case WeatherKind.rain:
        _cloud(canvas, const Offset(0, -12), 0.9);
        _drops(canvas, 4, length: 11);
      case WeatherKind.heavyRain:
        _cloud(canvas, const Offset(0, -12), 0.9, dark: true);
        _drops(canvas, 5, length: 15);
      case WeatherKind.freezingRain:
        _cloud(canvas, const Offset(0, -12), 0.9);
        _drops(canvas, 2, length: 10, from: 30, step: 26);
        _flakeAt(canvas, const Offset(56, 84), 6);
      case WeatherKind.snow:
        _cloud(canvas, const Offset(0, -12), 0.9);
        for (final c in const [Offset(32, 80), Offset(52, 88), Offset(70, 79)]) {
          _flakeAt(canvas, c, 6);
        }
      case WeatherKind.heavySnow:
        _cloud(canvas, const Offset(0, -12), 0.9, dark: true);
        for (final c in const [Offset(26, 78), Offset(42, 90), Offset(56, 78), Offset(70, 90), Offset(82, 78)]) {
          _flakeAt(canvas, c, 5);
        }
      case WeatherKind.thunder:
        _cloud(canvas, const Offset(0, -12), 0.9, dark: true);
        _drops(canvas, 2, length: 9, from: 26, step: 44);
        _boltAt(canvas);
    }
    canvas.restore();
  }

  void _sun(Canvas canvas, Offset c, double r) {
    canvas.drawCircle(
      c,
      r * 1.9,
      Paint()..shader = RadialGradient(colors: [_sunDeep.withValues(alpha: 0.35), _sunDeep.withValues(alpha: 0)])
          .createShader(Rect.fromCircle(center: c, radius: r * 1.9)),
    );
    final ray = Paint()
      ..color = _sunDeep
      ..strokeWidth = r * 0.16
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 8; i++) {
      final a = i * math.pi / 4;
      final d = Offset(math.cos(a), math.sin(a));
      canvas.drawLine(c + d * (r * 1.3), c + d * (r * 1.62), ray);
    }
    canvas.drawCircle(
      c,
      r,
      Paint()..shader = RadialGradient(center: const Alignment(-0.35, -0.35), colors: const [_sunLight, _sunDeep])
          .createShader(Rect.fromCircle(center: c, radius: r)),
    );
  }

  void _moon(Canvas canvas, Offset c, double r) {
    final disc = Path()..addOval(Rect.fromCircle(center: c, radius: r));
    final bite = Path()..addOval(Rect.fromCircle(center: c + Offset(r * 0.55, -r * 0.35), radius: r * 0.85));
    final crescent = Path.combine(PathOperation.difference, disc, bite);
    canvas.drawCircle(
      c,
      r * 1.5,
      Paint()..shader = RadialGradient(colors: [_moonDeep.withValues(alpha: 0.22), _moonDeep.withValues(alpha: 0)])
          .createShader(Rect.fromCircle(center: c, radius: r * 1.5)),
    );
    canvas.drawPath(
      crescent,
      Paint()..shader = const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [_moonLight, _moonDeep])
          .createShader(Rect.fromCircle(center: c, radius: r)),
    );
    _star(canvas, c + Offset(r * 0.75, -r * 0.55), r * 0.16);
  }

  void _star(Canvas canvas, Offset c, double r) {
    final p = Path();
    for (var i = 0; i < 8; i++) {
      final a = i * math.pi / 4 - math.pi / 2;
      final rr = i.isEven ? r : r * 0.35;
      final pt = c + Offset(math.cos(a), math.sin(a)) * rr;
      i == 0 ? p.moveTo(pt.dx, pt.dy) : p.lineTo(pt.dx, pt.dy);
    }
    canvas.drawPath(p..close(), Paint()..color = _moonLight);
  }

  /// Cloud of three puffs on a rounded base; [offset] and [scale] place it in the 100 box.
  void _cloud(Canvas canvas, Offset offset, double scale, {bool dark = false}) {
    canvas
      ..save()
      ..translate(offset.dx + 50 * (1 - scale), offset.dy + 50 * (1 - scale))
      ..scale(scale);
    final path = Path()
      ..addOval(Rect.fromCircle(center: const Offset(34, 60), radius: 15))
      ..addOval(Rect.fromCircle(center: const Offset(54, 50), radius: 21))
      ..addOval(Rect.fromCircle(center: const Offset(73, 61), radius: 14))
      ..addRRect(RRect.fromLTRBR(19, 56, 87, 75, const Radius.circular(10)));
    final bounds = path.getBounds();
    canvas
      ..drawPath(
        path.shift(const Offset(0, 3)),
        Paint()
          ..color = Colors.black.withValues(alpha: 0.25)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
      )
      ..drawPath(
        path,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: dark ? const [_darkTop, _darkBottom] : const [_cloudTop, _cloudBottom],
          ).createShader(bounds),
      )
      ..restore();
  }

  void _drops(Canvas canvas, int count, {required double length, double from = 24, double? step}) {
    final s = step ?? (56 / math.max(1, count - 1));
    final paint = Paint()
      ..color = _drop
      ..strokeWidth = 4.2
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < count; i++) {
      final x = from + i * s;
      final y = 74.0 + (i.isOdd ? 6 : 0);
      canvas.drawLine(Offset(x + 3, y), Offset(x + 3 - length * 0.35, y + length), paint);
    }
  }

  void _flakeAt(Canvas canvas, Offset c, double r) {
    final paint = Paint()
      ..color = _flake
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 3; i++) {
      final a = i * math.pi / 3;
      final d = Offset(math.cos(a), math.sin(a)) * r;
      canvas.drawLine(c - d, c + d, paint);
    }
  }

  void _fog(Canvas canvas) {
    final paint = Paint()
      ..color = const Color(0xFFC9D0DB)
      ..strokeWidth = 4.5
      ..strokeCap = StrokeCap.round;
    canvas
      ..drawLine(const Offset(20, 76), const Offset(72, 76), paint)
      ..drawLine(const Offset(30, 86), const Offset(84, 86), paint)
      ..drawLine(const Offset(18, 96), const Offset(64, 96), paint..color = const Color(0x99C9D0DB));
  }

  void _boltAt(Canvas canvas) {
    final bolt = Path()
      ..moveTo(52, 62)
      ..lineTo(40, 82)
      ..lineTo(50, 82)
      ..lineTo(44, 99)
      ..lineTo(64, 74)
      ..lineTo(53, 74)
      ..lineTo(60, 62)
      ..close();
    canvas
      ..drawPath(
        bolt,
        Paint()
          ..color = _bolt.withValues(alpha: 0.6)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
      )
      ..drawPath(bolt, Paint()..color = _bolt);
  }

  @override
  bool shouldRepaint(_WeatherPainter old) => old.kind != kind || old.isDay != isDay;
}
