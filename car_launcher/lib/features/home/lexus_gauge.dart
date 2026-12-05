import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/config.dart';

/// Lexus-style round gauge for the home page: tach ring 0–7k with a red zone from the redline,
/// a glowing marker instead of a needle, metallic bezel. Center content (speed, gear) comes from [child],
/// [bottom] sits in the opening at the bottom of the ring (radar chip).
///
/// Accent by rpm: white < 3000, blend to orange 3000–5000, orange glow from 5000,
/// red + blinking from 6000.
class LexusGauge extends StatefulWidget {
  const LexusGauge({super.key, required this.rpm, required this.child, this.bottom, this.alert});

  /// Engine rpm; null = no OBD (ring stays dark).
  final double? rpm;
  final Widget child;
  final Widget? bottom;

  /// Radar alert colour: tints the halo around the gauge.
  final Color? alert;

  static const maxRpm = 7000.0;
  static const blinkRpm = 6000.0;

  static const cold = Color(0xFFE8F4FF);
  static const orange = Color(0xFFFF8A1F);
  static const red = Color(0xFFFF3B30);

  static Color accentFor(double rpm) {
    if (rpm < 3000) return cold;
    if (rpm < 5000) return Color.lerp(cold, orange, (rpm - 3000) / 2000)!;
    if (rpm < blinkRpm) return orange;
    return red;
  }

  @override
  State<LexusGauge> createState() => _LexusGaugeState();
}

class _LexusGaugeState extends State<LexusGauge> with SingleTickerProviderStateMixin {
  late final AnimationController _blink = AnimationController(vsync: this, duration: const Duration(milliseconds: 260));

  @override
  void initState() {
    super.initState();
    _syncBlink();
  }

  @override
  void didUpdateWidget(LexusGauge old) {
    super.didUpdateWidget(old);
    _syncBlink();
  }

  void _syncBlink() {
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
              painter: _LexusPainter(
                rpm: rpm,
                live: widget.rpm != null,
                blink: _blink.value,
                alert: widget.alert,
              ),
              child: Stack(
                children: [
                  Center(
                    child: SizedBox.square(
                      dimension: r * 1.12,
                      child: FittedBox(fit: BoxFit.scaleDown, child: widget.child),
                    ),
                  ),
                  if (widget.bottom != null)
                    Positioned(
                      left: r * 0.42,
                      right: r * 0.42,
                      bottom: r * 0.13,
                      child: Center(child: FittedBox(fit: BoxFit.scaleDown, child: widget.bottom)),
                    ),
                ],
              ),
            ),
          ),
        );
      }),
    );
  }
}

class _LexusPainter extends CustomPainter {
  _LexusPainter({required this.rpm, required this.live, required this.blink, this.alert});

  final double rpm;
  final bool live;

  /// 0..1 while blinking in the red zone.
  final double blink;
  final Color? alert;

  static const _start = math.pi * 0.75; // 0 rpm at bottom-left, 270° sweep
  static const _sweep = math.pi * 1.5;
  static const _dim = Color(0xFF59606C);

  double _a(double v) => _start + _sweep * (v / LexusGauge.maxRpm).clamp(0.0, 1.0);

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    final redline = AppConfig.redlineRpm.toDouble();
    final base = live ? LexusGauge.accentFor(rpm) : _dim;
    // Blink: fade the accent towards dark red and back.
    final accent = blink > 0 ? Color.lerp(base, const Color(0xFF5A0F0B), blink)! : base;

    // Halo behind the face: radar alert wins, else rpm glow from 3000.
    final halo = alert ?? (live && rpm >= 3000 ? accent : null);
    if (halo != null) {
      final strong = alert != null || rpm >= 5000;
      canvas.drawCircle(
          c,
          r * 0.95,
          Paint()
            ..color = halo.withValues(alpha: strong ? 0.24 : 0.10)
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.16));
    }

    // Dark face.
    canvas.drawCircle(
        c,
        r * 0.94,
        Paint()
          ..shader = const RadialGradient(colors: [Color(0xFF15181E), Color(0xFF07080B)])
              .createShader(Rect.fromCircle(center: c, radius: r)));

    // Metallic bezel.
    final bezel = Rect.fromCircle(center: c, radius: r * 0.965);
    canvas.drawCircle(
        c,
        r * 0.965,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = r * 0.05
          ..shader = const SweepGradient(colors: [
            Color(0xFF5A606A),
            Color(0xFFE6EAF0),
            Color(0xFF6C727C),
            Color(0xFF2B2F36),
            Color(0xFFBFC5CE),
            Color(0xFF5A606A),
          ], stops: [0, 0.18, 0.4, 0.6, 0.82, 1]).createShader(bezel));
    canvas.drawCircle(
        c,
        r * 0.94,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = Colors.black);

    // Red zone.
    canvas.drawArc(
        Rect.fromCircle(center: c, radius: r * 0.84),
        _a(redline),
        _a(LexusGauge.maxRpm) - _a(redline),
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = r * 0.035
          ..color = LexusGauge.red.withValues(alpha: 0.75));

    // Ticks every 250, numerals every 1000; lit up to the current rpm.
    for (var v = 0; v <= LexusGauge.maxRpm; v += 250) {
      final a = _a(v.toDouble());
      final major = v % 1000 == 0;
      final half = v % 500 == 0;
      final outer = r * 0.89;
      final inner = outer - (major ? r * 0.09 : (half ? r * 0.055 : r * 0.03));
      final dir = Offset(math.cos(a), math.sin(a));
      final lit = live && v <= rpm;
      final inRed = v >= redline;
      canvas.drawLine(
          c + dir * inner,
          c + dir * outer,
          Paint()
            ..strokeWidth = major ? 3 : 1.5
            ..strokeCap = StrokeCap.round
            ..color = inRed ? LexusGauge.red : (lit ? accent : _dim));
      if (major) {
        final tp = TextPainter(
          text: TextSpan(
            text: '${v ~/ 1000}',
            style: TextStyle(
              fontFamily: 'Roboto',
              fontSize: r * 0.085,
              fontWeight: FontWeight.w500,
              color: v >= redline - 200 ? LexusGauge.red : (lit ? accent : const Color(0xFFAEB4BE)),
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, c + dir * (r * 0.68) - Offset(tp.width / 2, tp.height / 2));
      }
    }

    if (!live || rpm < 50) return;

    // Glowing rpm arc + marker dot.
    final arcR = r * 0.77;
    final arcRect = Rect.fromCircle(center: c, radius: arcR);
    final end = _a(rpm);
    canvas.drawArc(
        arcRect,
        _start,
        end - _start,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = r * 0.05
          ..strokeCap = StrokeCap.round
          ..color = accent.withValues(alpha: 0.45)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.04));
    canvas.drawArc(
        arcRect,
        _start,
        end - _start,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = r * 0.018
          ..strokeCap = StrokeCap.round
          ..shader = SweepGradient(
            startAngle: _start,
            endAngle: _start + _sweep,
            colors: [accent.withValues(alpha: 0.15), accent],
            stops: [0, (rpm / LexusGauge.maxRpm).clamp(0.01, 1.0)],
          ).createShader(arcRect));
    final m = c + Offset(math.cos(end), math.sin(end)) * arcR;
    canvas.drawCircle(
        m,
        r * 0.045,
        Paint()
          ..color = accent.withValues(alpha: 0.6)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.03));
    canvas.drawCircle(m, r * 0.022, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_LexusPainter o) => o.rpm != rpm || o.live != live || o.blink != blink || o.alert != alert;
}
