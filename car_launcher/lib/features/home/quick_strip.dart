import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config.dart';
import '../../core/platform/native_bridge.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import 'nearby.dart';
import 'prayer_times.dart';

/// Chips inside the status bar, between the clock and the status icons: next prayer + countdown,
/// nearest mosque, and the nearest fuel station once the tank is low. Each part is switched on/off in
/// Settings → Главный экран; takes no space when all are hidden.
///
/// When the room is short, parts are dropped by priority (see [_Fit]) instead of squeezing every
/// chip equally; the last few percent are absorbed by scaling down.
class QuickStrip extends ConsumerStatefulWidget {
  const QuickStrip({super.key, this.compact = false});

  final bool compact;

  @override
  ConsumerState<QuickStrip> createState() => _QuickStripState();
}

class _QuickStripState extends ConsumerState<QuickStrip> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    // Prayer countdown in minutes: refresh on every minute boundary
    _schedule();
  }

  void _schedule() {
    final now = DateTime.now();
    _timer = Timer(
      Duration(seconds: 60 - now.second, milliseconds: -now.millisecond + 50),
      () {
        if (!mounted) return;
        setState(() {});
        _schedule();
      },
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref
        .watch(carSettingsProvider)
        .when(data: (s) => s, loading: () => null, error: (_, __) => null);
    if (settings == null) return const SizedBox.shrink();

    _ChipSpec? prayer;
    if (settings.prayerShow) {
      final (lat, lon) = _coords(ref);
      final now = DateTime.now();
      final next = PrayerTimes.next(now, lat, lon);
      if (next != null) {
        final (p, at) = next;
        final left = at.difference(now);
        final soon = left.inMinutes < 10;
        prayer = _ChipSpec(
          icon: Icons.access_time_filled_rounded,
          title: '${p.label} ${_hm(at)}',
          detail: formatCountdown(left),
          color: soon ? AppColors.accent : AppColors.textPrimary,
          highlight: soon,
          onTap: () => _showPrayerDay(context, lat, lon),
        );
      }
    }

    // Mosque -> search "мечеть" in Yandex Navigator (its list has more mosques than OSM and road
    // distances). The straight-line distance to the nearest OSM mosque is shown when known.
    _ChipSpec? mosque;
    if (settings.mosqueShow) {
      final n = ref
          .watch(nearestProvider(PlaceKind.mosque))
          .when(data: (n) => n, loading: () => null, error: (_, __) => null);
      mosque = _ChipSpec(
        icon: Icons.mosque_rounded,
        title: n == null ? null : formatDistance(n.meters),
        onTap: () => _search(context, 'мечеть'),
      );
    }

    // Low fuel: fuel icon + "15 %  0.8 км" (amber, red below 10 %) -> route to the nearest petrol station.
    _ChipSpec? fuel;
    final pct = settings.fuelShow ? ref.watch(fuelLowProvider(settings.fuelLowPct)) : null;
    if (pct != null) {
      final n = ref
          .watch(nearestProvider(PlaceKind.fuel))
          .when(data: (n) => n, loading: () => null, error: (_, __) => null);
      final color = pct < 10 ? AppColors.error : AppColors.warning;
      fuel = _ChipSpec(
        icon: Icons.local_gas_station_rounded,
        title: '${pct.round()} %',
        detail: n == null ? null : formatDistance(n.meters),
        color: color,
        highlight: true,
        onTap: n == null ? null : () => _route(context, n, 'АЗС'),
      );
    }

    if (prayer == null && mosque == null && fuel == null) return const SizedBox.shrink();

    final compact = widget.compact;
    final scaler = MediaQuery.textScalerOf(context);
    return SizedBox(
      height: compact ? 44 : 50,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final fit = _Fit.choose(
            prayer: prayer,
            mosque: mosque,
            fuel: fuel,
            maxWidth: constraints.maxWidth,
            measure: (spec, title, detail) =>
                _Chip.naturalWidth(spec, compact, scaler, title: title, detail: detail),
          );
          final chips = [
            for (final (spec, title, detail) in fit.chips)
              _Chip(spec: spec, compact: compact, showTitle: title, showDetail: detail),
          ];
          return Align(
            alignment: Alignment.centerLeft,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: SizedBox(
                height: compact ? 44 : 50,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < chips.length; i++) ...[
                      if (i > 0) const SizedBox(width: _Fit.gap),
                      chips[i],
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

// ================================================================== fuel level

/// Fuel level in % of the tank: OBD PID 2F when connected, else the logbook estimate
/// (fuelLeft / tank · 100). Null when neither is known.
final fuelPctProvider = Provider<double?>((ref) {
  final obd = ref
      .watch(obdStateProvider)
      .when(data: (s) => s, loading: () => null, error: (_, __) => null);
  final level = obd != null && obd.connected ? obd.values['fuel'] : null;
  if (level != null) return level;
  final left = ref.watch(liveLogProvider).fuelLeft;
  return left == null ? null : left / AppConfig.fuelTankL * 100;
});

/// Hysteresis so the button does not blink while fuel sloshes in the tank:
/// appears below the threshold, disappears above threshold + 3 %.
bool _fuelLowLatched = false;

/// Fuel % when it is below [threshold] (with hysteresis), else null.
final fuelLowProvider = Provider.family<double?, int>((ref, threshold) {
  final pct = ref.watch(fuelPctProvider);
  if (pct == null) return null;
  if (pct < threshold) {
    _fuelLowLatched = true;
  } else if (pct > threshold + 3) {
    _fuelLowLatched = false;
  }
  return _fuelLowLatched ? pct : null;
});

// ================================================================== chips

class _ChipSpec {
  const _ChipSpec({
    required this.icon,
    this.title,
    this.detail,
    this.color = AppColors.textPrimary,
    this.highlight = false,
    this.onTap,
  });

  final IconData icon;
  final String? title;
  final String? detail;
  final Color color;
  final bool highlight;
  final VoidCallback? onTap;
}

/// Which chips and which of their parts fit. Steps, each taken only while the row is still too wide:
///   1. fuel: drop the distance (the tank % stays)
///   2. prayer: drop the countdown (name + time stay)
///   3. mosque: icon only
///   4. mosque: hidden
///   5. fuel: icon only (still red / amber)
///   6. prayer: icon only
/// The row may be scaled down to [minScale] before a step is taken; what is left after step 6 is scaled.
class _Fit {
  const _Fit(this.chips);

  /// (spec, show title, show detail) in display order.
  final List<(_ChipSpec, bool, bool)> chips;

  static const gap = 8.0;
  static const minScale = 0.85;

  static _Fit choose({
    required _ChipSpec? prayer,
    required _ChipSpec? mosque,
    required _ChipSpec? fuel,
    required double maxWidth,
    required double Function(_ChipSpec spec, bool title, bool detail) measure,
  }) {
    var pTitle = true, pDetail = true, mTitle = true, mShow = true, fTitle = true, fDetail = true;

    _Fit build() => _Fit([
      if (prayer != null) (prayer, pTitle, pDetail),
      if (mosque != null && mShow) (mosque, mTitle, false),
      if (fuel != null) (fuel, fTitle, fDetail),
    ]);

    bool fits(_Fit f) {
      var w = 0.0;
      for (final (spec, title, detail) in f.chips) {
        w += measure(spec, title, detail);
      }
      w += gap * (f.chips.length - 1);
      return w * minScale <= maxWidth;
    }

    final steps = <void Function()>[
      () => fDetail = false,
      () => pDetail = false,
      () => mTitle = false,
      () => mShow = false,
      () => fTitle = false,
      () => pTitle = false,
    ];
    var fit = build();
    for (final step in steps) {
      if (fits(fit)) break;
      step();
      fit = build();
    }
    return fit;
  }
}

/// Glass pill: icon + title + detail.
class _Chip extends StatelessWidget {
  const _Chip({
    required this.spec,
    required this.compact,
    this.showTitle = true,
    this.showDetail = true,
  });

  final _ChipSpec spec;
  final bool compact;
  final bool showTitle;
  final bool showDetail;

  static double _padH(bool compact) => compact ? 10 : 12;
  static double _iconSize(bool compact) => compact ? 22 : 24;
  static double _space(bool compact) => compact ? 6 : 8;

  static TextStyle _titleStyle(bool compact, Color color) => TextStyle(
    fontSize: compact ? 17 : 19,
    fontWeight: FontWeight.w600,
    color: color,
    fontFeatures: AppText.tabular,
  );

  static TextStyle _detailStyle(bool compact) => TextStyle(
    fontSize: compact ? 15 : 17,
    color: AppColors.textSecondary,
    fontFeatures: AppText.tabular,
  );

  static double _textWidth(String text, TextStyle style, TextScaler scaler) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    final w = painter.width;
    painter.dispose();
    return w;
  }

  /// Width of the chip with the given parts, border included.
  static double naturalWidth(
    _ChipSpec spec,
    bool compact,
    TextScaler scaler, {
    required bool title,
    required bool detail,
  }) {
    var w = 2 * _padH(compact) + 2 + _iconSize(compact);
    if (title && spec.title != null) {
      w += _space(compact) + _textWidth(spec.title!, _titleStyle(compact, spec.color), scaler);
    }
    if (detail && spec.detail != null) {
      w += _space(compact) + _textWidth(spec.detail!, _detailStyle(compact), scaler);
    }
    return w.ceilToDouble();
  }

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(compact ? 22 : 25);
    final color = spec.color;
    final title = showTitle ? spec.title : null;
    final detail = showDetail ? spec.detail : null;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: radius,
        onTap: spec.onTap,
        child: Ink(
          padding: EdgeInsets.symmetric(horizontal: _padH(compact)),
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(
              color: spec.highlight
                  ? color.withValues(alpha: 0.7)
                  : AppColors.glassBorder,
            ),
            gradient: LinearGradient(
              colors: spec.highlight
                  ? [
                      color.withValues(alpha: 0.22),
                      color.withValues(alpha: 0.08),
                    ]
                  : const [AppColors.glassHighlight, AppColors.glass],
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(spec.icon, size: _iconSize(compact), color: color),
              if (title != null) ...[
                SizedBox(width: _space(compact)),
                Text(title, style: _titleStyle(compact, color), maxLines: 1, softWrap: false),
              ],
              if (detail != null) ...[
                SizedBox(width: _space(compact)),
                Text(detail, style: _detailStyle(compact), maxLines: 1, softWrap: false),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

String _hm(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// Fallback when there is no GPS fix yet: Tashkent.
const _tashkent = (41.3111, 69.2797);

(double, double) _coords(WidgetRef ref) {
  final pos = ref
      .watch(lastPositionProvider)
      .when(data: (p) => p, loading: () => null, error: (_, __) => null);
  return pos == null ? _tashkent : (pos.latitude, pos.longitude);
}

/// Prayer chip tap: today's times.
void _showPrayerDay(BuildContext context, double lat, double lon) {
  final now = DateTime.now();
  final day = PrayerTimes.forDay(now, lat, lon);
  final next = PrayerTimes.next(now, lat, lon);
  showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text(
        'Время намаза сегодня',
        style: TextStyle(fontSize: 22),
      ),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final p in Prayer.values)
              if (day.times[p] != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          p.label,
                          style: TextStyle(
                            fontSize: 20,
                            color: !p.isPrayer
                                ? AppColors.textSecondary
                                : (next?.$1 == p && next!.$2.day == now.day
                                      ? AppColors.accent
                                      : AppColors.textPrimary),
                          ),
                        ),
                      ),
                      Text(
                        _hm(day.times[p]!),
                        style: TextStyle(
                          fontSize: 22,
                          fontFeatures: AppText.tabular,
                          color: !p.isPrayer
                              ? AppColors.textSecondary
                              : AppColors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
            const SizedBox(height: 10),
            const Text(
              'Расчёт по солнцу для вашего места: Фаджр и Иша — 15° под горизонтом, Аср — по ханафитскому мазхабу. '
              'Возможна разница 1–2 мин с расписанием мечети',
              style: TextStyle(
                fontSize: 13,
                color: AppColors.textSecondary,
                height: 1.35,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Закрыть'),
        ),
      ],
    ),
  );
}

Future<void> _search(BuildContext context, String query) async {
  final ok = await NativeBridge.openSearch(query);
  if (!ok && context.mounted) _navigatorFailed(context);
}

void _navigatorFailed(BuildContext context) {
  ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(
      content: Text(
        'Не удалось открыть навигатор',
        style: TextStyle(fontSize: 20),
      ),
    ),
  );
}

Future<void> _route(
  BuildContext context,
  NearestPlace n,
  String fallbackName,
) async {
  final ok = await NativeBridge.openRoute(
    n.place.lat,
    n.place.lon,
    n.place.name ?? fallbackName,
  );
  if (!ok && context.mounted) _navigatorFailed(context);
}
