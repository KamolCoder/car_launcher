import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/config.dart';
import '../lexus_gauge.dart';

/// "Sport" theme tachometer: big white numerals 0–7, ticks on the outer edge, red zone band from the redline,
/// a red needle (outer part of the radius, the center stays free for [child]), thick chrome bezel.
/// Lit ticks follow the rpm colour (white → orange → red, blinking from 6000) like [LexusGauge].
class SportGauge extends StatefulWidget {
  const SportGauge({super.key, required this.rpm, required this.child});

  /// null = no OBD: needle rests at 0, ticks unlit.
  final double? rpm;
  final Widget child;

  static const maxRpm = 7500.0;

  @override
  State<SportGauge> createState() => _SportGaugeState();
}

class _SportGaugeState extends State<SportGauge> with SingleTickerProviderStateMixin {
  late final AnimationController _blink = AnimationController(vsync: this, duration: const Duration(milliseconds: 260));

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(SportGauge old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    final on = (widget.rpm ?? 0) >= LexusGauge.blinkRpm;
    if (on && !_blink.isAnimating) {
      _blink.repeat(reverse: true);
    } else if (!on && _blink.isAnimating) {
      _blink
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _blink.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 1,
      child: LayoutBuilder(builder: (context, box) {
        final r = box.biggest.shortestSide / 2;
        return TweenAnimationBuilder<double>(
          tween: Tween(end: widget.rpm ?? 0),
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
          builder: (context, rpm, _) => AnimatedBuilder(
            animation: _blink,
            builder: (context, _) => CustomPaint(
              painter: _SportPainter(rpm: rpm, live: widget.rpm != null, blink: _blink.value),
              child: Center(
                child: SizedBox(
                  width: r * 0.95,
                  height: r * 1.05,
                  child: FittedBox(fit: BoxFit.scaleDown, child: widget.child),
                ),
              ),
            ),
          ),
        );
      }),
    );
  }
}

class _SportPainter extends CustomPainter {
  _SportPainter({required this.rpm, required this.live, required this.blink});

  final double rpm;
  final bool live;
  final double blink;

  // 0 rpm just left of the bottom, clockwise over 300° to 7500 at lower right.
  static const _start = math.pi * 0.56;
  static const _sweep = math.pi * 300 / 180;
  static const _needle = Color(0xFFFF2A1F);
  static const _dim = Color(0xFF4A505B);

  double _a(double v) => _start + _sweep * (v / SportGauge.maxRpm).clamp(0.0, 1.0);

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    final redline = AppConfig.redlineRpm.toDouble();
    final base = live ? LexusGauge.accentFor(rpm) : _dim;
    final accent = blink > 0 ? Color.lerp(base, const Color(0xFF5A0F0B), blink)! : base;

    // Soft glow at high rpm
    if (live && rpm >= 3000) {
      canvas.drawCircle(
          c,
          r * 0.96,
          Paint()
            ..color = accent.withValues(alpha: rpm >= 5000 ? 0.22 : 0.08)
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.14));
    }

    // Face: deep blue-black like an instrument cluster
    canvas.drawCircle(
        c,
        r * 0.93,
        Paint()
          ..shader = const RadialGradient(
            colors: [Color(0xFF1A2230), Color(0xFF0A0E15), Color(0xFF040507)],
            stops: [0, 0.7, 1],
          ).createShader(Rect.fromCircle(center: c, radius: r)));

    // Thick chrome bezel with a bright highlight on the upper left
    final bezel = Rect.fromCircle(center: c, radius: r * 0.955);
    canvas.drawCircle(
        c,
        r * 0.955,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = r * 0.075
          ..shader = const SweepGradient(colors: [
            Color(0xFF3C424C),
            Color(0xFF9AA1AC),
            Color(0xFFF4F6F9),
            Color(0xFF8C939E),
            Color(0xFF2A2E35),
            Color(0xFF6F7682),
            Color(0xFFD5DAE1),
            Color(0xFF3C424C),
          ], stops: [0, 0.12, 0.3, 0.42, 0.58, 0.72, 0.86, 1]).createShader(bezel));
    canvas.drawCircle(
        c,
        r * 0.915,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = Colors.black);

    // Red zone band on the outer edge
    canvas.drawArc(
        Rect.fromCircle(center: c, radius: r * 0.875),
        _a(redline),
        _a(SportGauge.maxRpm) - _a(redline),
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = r * 0.05
          ..color = LexusGauge.red.withValues(alpha: 0.9));

    // Ticks every 100 (minor), 500 (half), 1000 (major); numerals 0..7
    for (var v = 0; v <= SportGauge.maxRpm; v += 100) {
      final major = v % 1000 == 0;
      final half = v % 500 == 0;
      final a = _a(v.toDouble());
      final dir = Offset(math.cos(a), math.sin(a));
      final outer = r * 0.9;
      final len = major ? r * 0.1 : (half ? r * 0.06 : r * 0.025);
      final lit = live && v <= rpm;
      final inRed = v >= redline;
      canvas.drawLine(
          c + dir * (outer - len),
          c + dir * outer,
          Paint()
            ..strokeWidth = major ? r * 0.018 : (half ? r * 0.01 : r * 0.005)
            ..strokeCap = StrokeCap.butt
            ..color = inRed ? Colors.white : (lit ? accent : (major || half ? Colors.white : _dim)));
      if (major && v <= 7000) {
        final tp = TextPainter(
          text: TextSpan(
            text: '${v ~/ 1000}',
            style: TextStyle(
              fontFamily: 'Roboto',
              fontSize: r * 0.13,
              fontWeight: FontWeight.w600,
              color: lit && !inRed ? accent : Colors.white,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, c + dir * (r * 0.68) - Offset(tp.width / 2, tp.height / 2));
      }
    }

    // "x1000 об/мин" in the gap between 7500 and 0 (lower right)
    final unit = TextPainter(
      text: TextSpan(text: 'x1000 об/мин', style: TextStyle(fontFamily: 'Roboto', fontSize: r * 0.045, color: const Color(0xFF9AA1AC))),
      textDirection: TextDirection.ltr,
    )..layout();
    const ua = math.pi * 0.33;
    final up = c + Offset(math.cos(ua), math.sin(ua)) * (r * 0.72);
    unit.paint(canvas, up - Offset(unit.width / 2, unit.height / 2));

    // Needle: tapered red bar on the outer part of the radius, with glow
    final a = _a(rpm);
    final dir = Offset(math.cos(a), math.sin(a));
    final nrm = Offset(-dir.dy, dir.dx);
    final inner = c + dir * (r * 0.4);
    final tip = c + dir * (r * 0.9);
    final needle = Path()
      ..moveTo((inner + nrm * (r * 0.022)).dx, (inner + nrm * (r * 0.022)).dy)
      ..lineTo((tip + nrm * (r * 0.006)).dx, (tip + nrm * (r * 0.006)).dy)
      ..lineTo((tip - nrm * (r * 0.006)).dx, (tip - nrm * (r * 0.006)).dy)
      ..lineTo((inner - nrm * (r * 0.022)).dx, (inner - nrm * (r * 0.022)).dy)
      ..close();
    canvas.drawPath(
        needle,
        Paint()
          ..color = _needle.withValues(alpha: 0.7)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.03));
    canvas.drawPath(
        needle,
        Paint()
          ..shader = LinearGradient(colors: const [Color(0xFFB0140C), _needle, Color(0xFFFF7A6E)])
              .createShader(Rect.fromPoints(inner, tip)));
  }

  @override
  bool shouldRepaint(_SportPainter o) => o.rpm != rpm || o.live != live || o.blink != blink;
}
