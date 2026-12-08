part of 'journal_page.dart';

/// Trip details dialog (tap on a trip).
///   avg speed = km / moving time (old trips: km / start..end)
///   L/100 = liters / km · 100, cost = liters · price of the last refuel before the trip
Future<void> showTripDetails(BuildContext context, TripEntry t, double price) => showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: const Color(0xFF101318),
        insetPadding: const EdgeInsets.all(40),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(28),
          side: const BorderSide(color: AppColors.glassBorder),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100, maxHeight: 720),
          child: Padding(padding: const EdgeInsets.fromLTRB(32, 24, 24, 28), child: _TripDetails(t: t, price: price)),
        ),
      ),
    );

class _TripDetails extends StatelessWidget {
  const _TripDetails({required this.t, required this.price});

  final TripEntry t;
  final double price;

  static String _hm(double seconds) {
    final m = (seconds / 60).round();
    return m >= 60 ? '${m ~/ 60}:${(m % 60).toString().padLeft(2, '0')}' : '$m мин';
  }

  @override
  Widget build(BuildContext context) {
    // Without the stops (ignition off) inside the trip
    final total = t.drivingSeconds;
    final moving = t.movingSeconds;
    final avgBase = moving != null && moving > 60 ? moving : total;
    final avg = avgBase > 0 ? t.km / (avgBase / 3600) : null;
    final per100 = t.km > 1 ? t.liters * 100 / t.km : null;
    final cost = price > 0 && t.liters > 0 ? t.liters * price : null;
    final score = t.score;
    final scoreColor = score == null ? AppColors.textPrimary : EcoBarColors.forScore(score);

    final tiles = <Widget>[
      _Tile('Пробег', '${t.km.toStringAsFixed(1)} км',
          caption: t.odoStart != null && t.odoEnd != null ? '${formatKm(t.odoStart!)} – ${formatKm(t.odoEnd!)}' : null),
      _Tile('Время', _hm(total),
          caption: moving != null ? 'в движении ${_hm(moving)}' : 'мотор ${_hm(t.seconds)}'),
      if (t.stops > 0)
        _Tile('Стоянки', '${t.stops}', caption: 'всего ${_hm(t.parkedSeconds)}, зажигание выкл.'),
      if (t.idleSeconds != null)
        _Tile('Холостой ход', _hm(t.idleSeconds!),
            caption: total > 0 ? '${(t.idleSeconds! / total * 100).round()} % времени' : null),
      _Tile('Ср. скорость', avg == null ? '—' : '${avg.round()} км/ч', caption: 'макс ${t.maxSpeed.round()} км/ч'),
      _Tile('Топливо', '${t.liters.toStringAsFixed(t.liters < 10 ? 2 : 1)} л',
          caption: per100 == null ? null : '${per100.toStringAsFixed(1)} л/100 км'),
      _Tile('Стоимость', cost == null ? '—' : _sum(cost),
          caption: price > 0 ? '${formatKm(price)} сум/л' : 'укажите цену бензина'),
      if (score != null)
        _Tile('Стиль', '${score.round()}', color: scoreColor, caption: EcoBarColors.labelFor(score)),
      if (t.harshAccel != null)
        _Tile('Резкие манёвры', '${t.harshAccel} / ${t.harshBrake ?? 0}',
            color: (t.harshAccel! + (t.harshBrake ?? 0)) > 0 ? AppColors.warning : null, caption: 'разгоны / торможения'),
      if (t.maxRpm != null)
        _Tile('Макс. обороты', '${(t.maxRpm! / 10).round() * 10}',
            caption: t.highRpmSeconds != null ? '> 3500: ${_hm(t.highRpmSeconds!)}' : null),
      if (t.maxCoolant != null)
        _Tile('Макс. темп. ОЖ', '${t.maxCoolant!.round()}°',
            color: t.maxCoolant! >= 105 ? AppColors.error : (t.maxCoolant! >= 101 ? AppColors.warning : null)),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(_date(t.start), style: AppText.display.copyWith(fontSize: 34)),
            const SizedBox(width: 16),
            Text('${_time(t.start)} – ${_time(t.end)}',
                style: const TextStyle(fontSize: 22, color: AppColors.textSecondary, fontFeatures: _tabular)),
            const Spacer(),
            IconButton(
              iconSize: 32,
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close_rounded, color: AppColors.textSecondary),
            ),
          ],
        ),
        const SizedBox(height: 16),
        LayoutBuilder(builder: (context, box) {
          final cols = box.maxWidth > 800 ? 5 : 3;
          final w = (box.maxWidth - (cols - 1) * 12) / cols;
          return Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [for (final tile in tiles) SizedBox(width: w, height: 106, child: tile)],
          );
        }),
        const SizedBox(height: 20),
        Expanded(
          child: t.speeds.length >= 3
              ? Panel(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('СКОРОСТЬ', style: AppText.label),
                      const SizedBox(height: 8),
                      Expanded(child: CustomPaint(size: Size.infinite, painter: _SpeedChart(t.speeds, t.start))),
                    ],
                  ),
                )
              : Center(
                  child: Text(
                    t.hasDetails ? 'График скорости — для поездок от 30 секунд' : 'Подробности записываются для новых поездок',
                    style: const TextStyle(fontSize: 18, color: AppColors.textTertiary),
                  ),
                ),
        ),
      ],
    );
  }
}

/// Score colours and labels shared with the eco bar (kept here to avoid importing home widgets).
abstract final class EcoBarColors {
  static Color forScore(double s) => s < 40 ? AppColors.error : (s < 70 ? AppColors.warning : AppColors.ok);
  static String labelFor(double s) => s < 40 ? 'Высокий расход' : (s < 70 ? 'Средне' : 'Экономично');
}

class _Tile extends StatelessWidget {
  const _Tile(this.label, this.value, {this.caption, this.color});

  final String label;
  final String value;
  final String? caption;
  final Color? color;

  @override
  Widget build(BuildContext context) => Panel(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label.toUpperCase(), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.label.copyWith(fontSize: 13)),
            const Spacer(),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(value,
                  style: TextStyle(fontSize: 26, color: color ?? AppColors.textPrimary, fontFeatures: _tabular)),
            ),
            if (caption != null)
              Text(caption!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, color: AppColors.textSecondary, fontFeatures: _tabular)),
          ],
        ),
      );
}

/// Speed line (one point every 10 s) with a soft fill; y grid every 20 km/h, time labels along x.
class _SpeedChart extends CustomPainter {
  _SpeedChart(this.speeds, this.start);

  final List<int> speeds;
  final DateTime start;

  static const _step = Duration(seconds: 10);

  @override
  void paint(Canvas canvas, Size size) {
    const left = 36.0;
    const bottom = 22.0;
    final w = size.width - left;
    final h = size.height - bottom;
    final top = math.max(40, ((speeds.reduce(math.max) + 10) / 20).ceil() * 20).toDouble();
    TextPainter label(String s) => TextPainter(
          text: TextSpan(text: s, style: const TextStyle(fontFamily: 'Roboto', fontSize: 12, color: AppColors.textTertiary)),
          textDirection: TextDirection.ltr,
        )..layout();

    final grid = Paint()
      ..color = Colors.white.withValues(alpha: 0.07)
      ..strokeWidth = 1;
    for (var v = 0; v <= top; v += 20) {
      final y = h - v / top * h;
      canvas.drawLine(Offset(left, y), Offset(size.width, y), grid);
      final tp = label('$v');
      tp.paint(canvas, Offset(left - tp.width - 6, y - tp.height / 2));
    }

    final n = speeds.length;
    Offset pt(int i) => Offset(left + i / (n - 1) * w, h - speeds[i] / top * h);
    final line = Path()..moveTo(pt(0).dx, pt(0).dy);
    for (var i = 1; i < n; i++) {
      line.lineTo(pt(i).dx, pt(i).dy);
    }
    final fill = Path.from(line)
      ..lineTo(left + w, h)
      ..lineTo(left, h)
      ..close();
    canvas.drawPath(
        fill,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [AppColors.accent.withValues(alpha: 0.35), AppColors.accent.withValues(alpha: 0.02)],
          ).createShader(Rect.fromLTWH(left, 0, w, h)));
    canvas.drawPath(
        line,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2
          ..strokeJoin = StrokeJoin.round
          ..color = AppColors.accent);

    // Up to 6 time labels
    final ticks = math.min(6, n - 1);
    for (var k = 0; k <= ticks; k++) {
      final i = (k / ticks * (n - 1)).round();
      final tp = label(_time(start.add(_step * i)));
      final x = (left + i / (n - 1) * w - tp.width / 2).clamp(left, size.width - tp.width);
      tp.paint(canvas, Offset(x, h + 6));
    }
  }

  @override
  bool shouldRepaint(_SpeedChart old) => old.speeds != speeds;
}
