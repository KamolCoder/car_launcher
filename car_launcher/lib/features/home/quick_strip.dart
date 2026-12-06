import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config.dart';
import '../../core/platform/native_bridge.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import 'nearby.dart';
import 'prayer_times.dart';

/// Home row under the status bar: next prayer + countdown, nearest mosque, and the nearest fuel station
/// once the tank is low. Each part is switched on/off in Settings → Главный экран; hidden when all are off.
class QuickStrip extends ConsumerWidget {
  const QuickStrip({super.key, this.compact = false, this.gap = 20});

  final bool compact;

  /// Space under the strip (the strip takes it only when it is visible).
  final double gap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref
        .watch(carSettingsProvider)
        .when(data: (s) => s, loading: () => null, error: (_, __) => null);
    if (settings == null) return const SizedBox.shrink();

    final fuelLow =
        settings.fuelShow &&
        ref.watch(fuelLowProvider(settings.fuelLowPct)) != null;
    final chips = <Widget>[
      if (settings.prayerShow) _PrayerChip(compact: compact),
      if (settings.mosqueShow)
        _PlaceChip(kind: PlaceKind.mosque, compact: compact),
      if (fuelLow) _FuelChip(lowPct: settings.fuelLowPct, compact: compact),
    ];
    if (chips.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: EdgeInsets.only(bottom: gap),
      child: SizedBox(
        height: compact ? 46 : 54,
        child: Row(
          children: [
            for (var i = 0; i < chips.length; i++) ...[
              if (i > 0) SizedBox(width: compact ? 10 : 14),
              Flexible(child: chips[i]),
            ],
          ],
        ),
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

class _Chip extends StatelessWidget {
  const _Chip({
    required this.icon,
    required this.title,
    this.detail,
    this.color = AppColors.textPrimary,
    this.highlight = false,
    this.onTap,
    required this.compact,
  });

  final IconData icon;
  final String title;
  final String? detail;
  final Color color;
  final bool highlight;
  final VoidCallback? onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(compact ? 23 : 27);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: Ink(
          padding: EdgeInsets.symmetric(horizontal: compact ? 14 : 18),
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(
              color: highlight
                  ? color.withValues(alpha: 0.7)
                  : AppColors.glassBorder,
            ),
            gradient: LinearGradient(
              colors: highlight
                  ? [
                      color.withValues(alpha: 0.22),
                      color.withValues(alpha: 0.08),
                    ]
                  : const [AppColors.glassHighlight, AppColors.glass],
            ),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: compact ? 22 : 26, color: color),
                SizedBox(width: compact ? 8 : 10),
                Text(
                  title,
                  style: TextStyle(
                    fontSize: compact ? 17 : 20,
                    fontWeight: FontWeight.w600,
                    color: color,
                    fontFeatures: AppText.tabular,
                  ),
                ),
                if (detail != null) ...[
                  SizedBox(width: compact ? 8 : 10),
                  Text(
                    detail!,
                    style: TextStyle(
                      fontSize: compact ? 15 : 17,
                      color: AppColors.textSecondary,
                      fontFeatures: AppText.tabular,
                    ),
                  ),
                ],
                if (onTap != null) ...[
                  const SizedBox(width: 4),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: compact ? 20 : 24,
                    color: AppColors.textTertiary,
                  ),
                ],
              ],
            ),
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

/// "Аср 15:13 · через 1 ч 12 мин"; highlighted during the last 10 minutes. Tap: today's times.
class _PrayerChip extends ConsumerStatefulWidget {
  const _PrayerChip({required this.compact});

  final bool compact;

  @override
  ConsumerState<_PrayerChip> createState() => _PrayerChipState();
}

class _PrayerChipState extends ConsumerState<_PrayerChip> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    // Countdown in minutes: refresh on every minute boundary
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

  void _showDay(double lat, double lon) {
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

  @override
  Widget build(BuildContext context) {
    final (lat, lon) = _coords(ref);
    final now = DateTime.now();
    final next = PrayerTimes.next(now, lat, lon);
    if (next == null) return const SizedBox.shrink();
    final (prayer, at) = next;
    final left = at.difference(now);
    final soon = left.inMinutes < 10;
    return _Chip(
      icon: Icons.access_time_filled_rounded,
      title: '${prayer.label} ${_hm(at)}',
      // Split screen: no room for the word, the countdown alone is clear
      detail: widget.compact ? formatCountdown(left) : 'через ${formatCountdown(left)}',
      color: soon ? AppColors.accent : AppColors.textPrimary,
      highlight: soon,
      compact: widget.compact,
      onTap: () => _showDay(lat, lon),
    );
  }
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
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Не удалось открыть навигатор',
          style: TextStyle(fontSize: 20),
        ),
      ),
    );
  }
}

/// "Мечеть 1.2 км" -> route in Yandex Navigator. Hidden until a mosque is found within 5 km.
class _PlaceChip extends ConsumerWidget {
  const _PlaceChip({required this.kind, required this.compact});

  final PlaceKind kind;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nearest = ref
        .watch(nearestProvider(kind))
        .when(data: (n) => n, loading: () => null, error: (_, __) => null);
    if (nearest == null) return const SizedBox.shrink();
    return _Chip(
      icon: Icons.mosque_rounded,
      title: 'Мечеть',
      detail: formatDistance(nearest.meters),
      compact: compact,
      onTap: () => _route(context, nearest, 'Мечеть'),
    );
  }
}

/// Low fuel: "Заправка 0.8 км · бак 15 %" (amber, red below 10 %) -> route to the nearest petrol station.
class _FuelChip extends ConsumerWidget {
  const _FuelChip({required this.lowPct, required this.compact});

  final int lowPct;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pct = ref.watch(fuelLowProvider(lowPct));
    if (pct == null) return const SizedBox.shrink();
    final nearest = ref
        .watch(nearestProvider(PlaceKind.fuel))
        .when(data: (n) => n, loading: () => null, error: (_, __) => null);
    final liters = pct / 100 * AppConfig.fuelTankL;
    final color = pct < 10 ? AppColors.error : AppColors.warning;
    final tank = compact ? '${pct.round()} %' : 'бак ${pct.round()} % · ${liters.toStringAsFixed(0)} л';
    return _Chip(
      icon: Icons.local_gas_station_rounded,
      title: nearest == null
          ? 'Мало топлива'
          : 'Заправка ${formatDistance(nearest.meters)}',
      detail: tank,
      color: color,
      highlight: true,
      compact: compact,
      onTap: nearest == null ? null : () => _route(context, nearest, 'АЗС'),
    );
  }
}
