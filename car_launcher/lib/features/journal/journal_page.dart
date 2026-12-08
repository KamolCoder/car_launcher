import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/native_bridge.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/panel.dart';
import '../home/home_cards.dart';

part 'trip_details.dart';

const _tabular = AppText.tabular;
const _months = ['янв', 'фев', 'мар', 'апр', 'мая', 'июн', 'июл', 'авг', 'сен', 'окт', 'ноя', 'дек'];

String _date(DateTime d) => '${d.day} ${_months[d.month - 1]}';
String _time(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
String _duration(double seconds) {
  final m = (seconds / 60).round();
  return m >= 60 ? '${m ~/ 60} ч ${m % 60} мин' : '$m мин';
}

String _sum(double v) => '${formatKm(v)} сум';

/// Price per liter at [t]: the last refuel with a price before it, else the current price setting.
/// Trip cost = computed liters · price.
double priceAt(DateTime t, List<FuelEntry> fuel, double fallback) {
  FuelEntry? best;
  for (final f in fuel) {
    if (f.price > 0 && !f.ts.isAfter(t) && (best == null || f.ts.isAfter(best.ts))) best = f;
  }
  return best?.price ?? fallback;
}

/// Selected journal tab; home cards set it before switching to the journal page.
final journalTab = ValueNotifier<int>(0);

abstract final class JournalTabs {
  static const mileage = 0;
  static const trips = 1;
  static const fuel = 2;
  static const accel = 3;
  static const service = 4;
}

/// Third page: mileage, trips, refuels, 0-100, service.
class JournalPage extends StatelessWidget {
  const JournalPage({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
        valueListenable: journalTab,
        builder: (context, tab, _) => _JournalBody(tab: tab),
      );
}

class _JournalBody extends StatelessWidget {
  const _JournalBody({required this.tab});

  static const _tabs = ['Пробег', 'Поездки', 'Заправки', 'Разгон', 'ТО'];

  final int tab;

  @override
  Widget build(BuildContext context) {
    void setTab(int i) => journalTab.value = i;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text('ЖУРНАЛ', style: AppText.label.copyWith(fontSize: 18)),
            const SizedBox(width: 24),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (var i = 0; i < _tabs.length; i++)
                      _TabChip(text: _tabs[i], active: i == tab, onTap: () => setTab(i)),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 250),
            child: KeyedSubtree(
              key: ValueKey(tab),
              child: switch (tab) {
                0 => const _MileageTab(),
                1 => const _TripsTab(),
                2 => const _FuelTab(),
                3 => const _AccelTab(),
                _ => const _ServiceTab(),
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _TabChip extends StatelessWidget {
  const _TabChip({required this.text, required this.active, required this.onTap});

  final String text;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: GestureDetector(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            color: active ? AppColors.accent.withValues(alpha: 0.16) : AppColors.glass,
            border: Border.all(color: active ? AppColors.accent.withValues(alpha: 0.6) : AppColors.glassBorder),
          ),
          child: Text(
            text,
            style: TextStyle(fontSize: 18, color: active ? AppColors.accent : AppColors.textSecondary),
          ),
        ),
      ),
    );
  }
}

/// Loads [future] and rebuilds on [reload].
class _Loader<T> extends StatefulWidget {
  const _Loader({required this.load, required this.builder});

  final Future<T> Function() load;
  final Widget Function(BuildContext context, T data, VoidCallback reload) builder;

  @override
  State<_Loader<T>> createState() => _LoaderState<T>();
}

class _LoaderState<T> extends State<_Loader<T>> {
  late Future<T> _future = widget.load();

  void _reload() => setState(() => _future = widget.load());

  @override
  Widget build(BuildContext context) => FutureBuilder<T>(
        future: _future,
        builder: (context, snap) {
          if (snap.hasError) {
            return Center(child: Text('Ошибка: ${snap.error}', style: const TextStyle(color: AppColors.error)));
          }
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          return widget.builder(context, snap.data as T, _reload);
        },
      );
}

// ================================================================== mileage

class _MileageTab extends ConsumerWidget {
  const _MileageTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final log = ref.watch(liveLogProvider);
    return _Loader<(List<DailyEntry>, List<FuelEntry>, CarSettings)>(
      load: () async => (await LogApi.dailyList(31), await LogApi.fuelList(), await LogApi.settings()),
      builder: (context, data, reload) {
        final (days, fuel, settings) = data;
        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day);
        double since(DateTime from) => days.where((d) => !d.day.isBefore(from)).fold(0.0, (a, d) => a + d.km);
        // Fuel cost per day = computed liters · price of the last refuel before that day
        double costSince(DateTime from) => days
            .where((d) => !d.day.isBefore(from))
            .fold(0.0, (a, d) => a + d.liters * priceAt(d.day.add(const Duration(hours: 23)), fuel, settings.fuelPrice));
        String? costCaption(DateTime from) {
          final c = costSince(from);
          return c > 0 ? '≈ ${_sum(c)}' : null;
        }
        final weekStart = today.subtract(Duration(days: today.weekday - 1));
        final monthStart = DateTime(now.year, now.month);
        final week = since(weekStart);
        final month = since(monthStart);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 130,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    flex: 3,
                    child: InfoCard(
                      label: 'ОДОМЕТР',
                      icon: Icons.speed_rounded,
                      caption: log.odometerSet ? 'нажмите, чтобы исправить' : 'нажмите и введите пробег с панели',
                      glow: log.odometerSet ? null : AppColors.warning,
                      onTap: () async {
                        final km = await askNumber(context, 'Пробег по панели приборов, км', initial: log.odometer);
                        if (km != null) {
                          await LogApi.setOdometer(km);
                          reload();
                        }
                      },
                      child: ValueUnit(value: log.odometer == null ? '—' : formatKm(log.odometer!), unit: 'км'),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    flex: 2,
                    child: InfoCard(
                      label: 'СЕГОДНЯ',
                      icon: Icons.today_rounded,
                      caption: costCaption(today),
                      child: ValueUnit(value: (log.todayKm ?? 0).toStringAsFixed(1), unit: 'км'),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    flex: 2,
                    child: InfoCard(
                      label: 'НЕДЕЛЯ',
                      icon: Icons.date_range_rounded,
                      caption: costCaption(weekStart),
                      child: ValueUnit(value: week.toStringAsFixed(0), unit: 'км'),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    flex: 2,
                    child: InfoCard(
                      label: 'МЕСЯЦ',
                      icon: Icons.calendar_month_rounded,
                      caption: costCaption(monthStart),
                      child: ValueUnit(value: month.toStringAsFixed(0), unit: 'км'),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Expanded(
              child: Panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text('КМ ПО ДНЯМ · 30 ДНЕЙ', style: AppText.label),
                    const SizedBox(height: 16),
                    Expanded(child: _DailyChart(days: days, today: today)),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _DailyChart extends StatelessWidget {
  const _DailyChart({required this.days, required this.today});

  final List<DailyEntry> days;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final byDay = {for (final d in days) DateTime(d.day.year, d.day.month, d.day.day): d.km};
    final values = [
      for (var i = 29; i >= 0; i--) (today.subtract(Duration(days: i)), byDay[today.subtract(Duration(days: i))] ?? 0.0),
    ];
    return CustomPaint(painter: _BarsPainter(values), size: Size.infinite);
  }
}

class _BarsPainter extends CustomPainter {
  _BarsPainter(this.values);

  final List<(DateTime, double)> values;

  @override
  void paint(Canvas canvas, Size size) {
    const labelH = 22.0;
    const valueH = 20.0;
    final maxV = values.fold(0.0, (a, v) => math.max(a, v.$2));
    final scaleMax = maxV <= 0 ? 1.0 : maxV;
    final slot = size.width / values.length;
    final barW = slot * 0.62;
    final chartH = size.height - labelH - valueH;

    for (var i = 0; i < values.length; i++) {
      final (day, km) = values[i];
      final x = i * slot + (slot - barW) / 2;
      final h = math.max(km > 0 ? 4.0 : 2.0, chartH * km / scaleMax);
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(x, valueH + chartH - h, barW, h),
        Radius.circular(math.min(6, barW / 2)),
      );
      final isToday = i == values.length - 1;
      canvas.drawRRect(
        rect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: km > 0
                ? [AppColors.accent, AppColors.accent.withValues(alpha: isToday ? 0.6 : 0.25)]
                : [AppColors.textTertiary, AppColors.textTertiary],
          ).createShader(rect.outerRect),
      );

      if (km == maxV && km > 0 || isToday && km > 0) {
        _text(canvas, km.toStringAsFixed(0), Offset(x + barW / 2, valueH + chartH - h - 18), 13, AppColors.textPrimary);
      }
      if (day.day == 1 || i % 5 == 4 || isToday) {
        _text(canvas, '${day.day}', Offset(x + barW / 2, size.height - labelH + 4), 13, AppColors.textSecondary);
      }
    }
  }

  void _text(Canvas canvas, String s, Offset center, double size, Color color) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: TextStyle(fontSize: size, color: color, fontFeatures: _tabular)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(center.dx - tp.width / 2, center.dy));
  }

  @override
  bool shouldRepaint(_BarsPainter old) => old.values != values;
}

// ================================================================== trips

class _TripsTab extends StatelessWidget {
  const _TripsTab();

  @override
  Widget build(BuildContext context) {
    return _Loader<(List<TripEntry>, List<FuelEntry>, CarSettings)>(
      load: () async => (await LogApi.tripList(100), await LogApi.fuelList(), await LogApi.settings()),
      builder: (context, data, _) {
        final (all, fuel, settings) = data;
        final trips = [for (final t in all) if (t.km >= 0.1) t];
        if (trips.isEmpty) {
          return _Empty('Поездок пока нет. Поездка — от включения зажигания до стоянки дольше ${settings.tripMergeMin} мин.');
        }
        return ListView.separated(
          itemCount: trips.length,
          separatorBuilder: (_, __) => const SizedBox(height: 10),
          itemBuilder: (context, i) {
            final t = trips[i];
            // Average over the time in motion (stops with the ignition off and idling excluded when known)
            final moving = t.movingSeconds;
            final hours = (moving != null && moving > 60 ? moving : t.drivingSeconds) / 3600;
            final avg = hours > 0 ? t.km / hours : 0.0;
            final per100 = t.km > 1 ? t.liters * 100 / t.km : null;
            final price = priceAt(t.start, fuel, settings.fuelPrice);
            final cost = price > 0 && t.liters > 0 ? t.liters * price : null;
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => showTripDetails(context, t, price),
              child: Panel(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              child: Row(
                children: [
                  SizedBox(
                    width: 150,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_date(t.start), style: const TextStyle(fontSize: 20, color: AppColors.textPrimary)),
                        Text(
                          t.state == 'active'
                              ? '${_time(t.start)} – сейчас'
                              : '${_time(t.start)} – ${_time(t.end)}',
                          style: const TextStyle(fontSize: 15, color: AppColors.textSecondary, fontFeatures: _tabular),
                        ),
                        if (t.state == 'paused')
                          const Text('стоянка, продолжится',
                              style: TextStyle(fontSize: 13, color: AppColors.accent))
                        else if (t.stops > 0)
                          Text(
                            'стоянок ${t.stops} · ${_duration(t.parkedSeconds)}',
                            style: const TextStyle(fontSize: 13, color: AppColors.textTertiary),
                          ),
                      ],
                    ),
                  ),
                  _Stat(value: t.km.toStringAsFixed(1), unit: 'км'),
                  _Stat(value: _duration(t.drivingSeconds), unit: ''),
                  _Stat(value: avg.toStringAsFixed(0), unit: 'км/ч ср.'),
                  _Stat(value: t.maxSpeed.toStringAsFixed(0), unit: 'км/ч макс'),
                  _Stat(value: per100 == null ? '—' : per100.toStringAsFixed(1), unit: 'л/100км'),
                  _Stat(value: cost == null ? '—' : formatKm(cost), unit: 'сум'),
                  const Icon(Icons.chevron_right_rounded, color: AppColors.textTertiary),
                ],
              ),
              ),
            );
          },
        );
      },
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.value, required this.unit});

  final String value;
  final String unit;

  @override
  Widget build(BuildContext context) => Expanded(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Flexible(
              child: Text(
                value,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 24, color: AppColors.textPrimary, fontFeatures: _tabular),
              ),
            ),
            if (unit.isNotEmpty) ...[
              const SizedBox(width: 5),
              Flexible(
                child: Text(unit, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, color: AppColors.textSecondary)),
              ),
            ],
          ],
        ),
      );
}

class _Empty extends StatelessWidget {
  const _Empty(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Center(
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 20, color: AppColors.textSecondary, height: 1.5),
        ),
      );
}

// ================================================================== fuel

class _FuelTab extends ConsumerWidget {
  const _FuelTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final log = ref.watch(liveLogProvider);
    return _Loader<(List<FuelEntry>, FuelStats)>(
      load: () async => (await LogApi.fuelList(), await LogApi.fuelStats()),
      builder: (context, data, reload) {
        final (entries, stats) = data;
        final suggested = stats.suggestedVe;

        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 360,
              child: ListView(
                children: [
                  FilledButton.icon(
                    onPressed: () async {
                      final settings = await LogApi.settings();
                      if (!context.mounted) return;
                      final saved = await showDialog<bool>(
                        context: context,
                        builder: (_) => _FuelDialog(price: settings.fuelPrice),
                      );
                      if (saved == true) {
                        ref.invalidate(carSettingsProvider); // price may have changed
                        reload();
                      }
                    },
                    icon: const Icon(Icons.add_rounded, size: 28),
                    label: const Text('Заправка', style: TextStyle(fontSize: 22)),
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(68)),
                  ),
                  const SizedBox(height: 16),
                  Panel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('ЭТОТ МЕСЯЦ', style: AppText.label),
                        const SizedBox(height: 12),
                        _KeyValue('Потрачено', _sum(stats.monthCost)),
                        _KeyValue('Залито', '${stats.monthLiters.toStringAsFixed(1)} л'),
                        _KeyValue('Пробег', '${stats.monthKm.toStringAsFixed(0)} км'),
                        _KeyValue('Цена километра', stats.costPerKm == null ? '—' : _sum(stats.costPerKm!)),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Panel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('БАК', style: AppText.label),
                        const SizedBox(height: 12),
                        _KeyValue('Осталось ~', log.fuelLeft == null ? '—' : '${log.fuelLeft!.toStringAsFixed(1)} л'),
                        _KeyValue('Запас хода ~', log.range == null ? '—' : '${log.range!.round()} км'),
                        _KeyValue('С заправки', log.sinceRefuelKm == null ? '—' : '${log.sinceRefuelKm!.toStringAsFixed(0)} км'),
                        const SizedBox(height: 8),
                        const Text(
                          'Остаток считается от последнего полного бака (35 л) минус расход по OBD.',
                          style: TextStyle(fontSize: 14, color: AppColors.textSecondary, height: 1.4),
                        ),
                      ],
                    ),
                  ),
                  if (stats.lastReal != null && stats.lastComputed != null) ...[
                    const SizedBox(height: 16),
                    Panel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('ТОЧНОСТЬ РАСХОДА', style: AppText.label),
                          const SizedBox(height: 12),
                          _KeyValue('Реальный', '${stats.lastReal!.toStringAsFixed(2)} л/100км'),
                          _KeyValue('По OBD', '${stats.lastComputed!.toStringAsFixed(2)} л/100км'),
                          _KeyValue('VE сейчас', stats.ve.toStringAsFixed(3)),
                          if (suggested != null && (suggested - stats.ve).abs() > 0.005) ...[
                            const SizedBox(height: 8),
                            Text(
                              'VE = ${stats.ve.toStringAsFixed(3)} × ${stats.lastReal!.toStringAsFixed(2)} / '
                              '${stats.lastComputed!.toStringAsFixed(2)} = ${suggested.toStringAsFixed(3)}',
                              style: const TextStyle(fontSize: 15, color: AppColors.textSecondary, fontFeatures: _tabular),
                            ),
                            const SizedBox(height: 8),
                            OutlinedButton(
                              onPressed: () async {
                                await LogApi.setSetting('ve', suggested);
                                ref.invalidate(carSettingsProvider);
                                reload();
                              },
                              child: Text('Применить VE ${suggested.toStringAsFixed(3)}', style: const TextStyle(fontSize: 18)),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: entries.isEmpty
                  ? const _Empty('Заправок пока нет.\nДобавляйте каждую заправку — так считается реальный расход\nи стоимость километра.')
                  : ListView.separated(
                      itemCount: entries.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (context, i) {
                        final f = entries[i];
                        return GestureDetector(
                          onLongPress: () async {
                            final ok = await _confirm(context, 'Удалить заправку ${_date(f.ts)}?');
                            if (ok) {
                              await LogApi.deleteFuel(f.id);
                              reload();
                            }
                          },
                          child: Panel(
                            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                            child: Row(
                              children: [
                                Icon(
                                  f.full ? Icons.local_gas_station_rounded : Icons.water_drop_outlined,
                                  color: f.full ? AppColors.accent : AppColors.textSecondary,
                                ),
                                const SizedBox(width: 16),
                                SizedBox(
                                  width: 110,
                                  child: Text(_date(f.ts), style: const TextStyle(fontSize: 20, color: AppColors.textPrimary)),
                                ),
                                _Stat(value: formatKm(f.liters * f.price), unit: 'сум'),
                                _Stat(value: f.liters.toStringAsFixed(1), unit: 'л'),
                                _Stat(value: formatKm(f.odo), unit: 'км'),
                                _Stat(value: f.real == null ? (f.full ? 'полный' : 'долив') : f.real!.toStringAsFixed(1), unit: f.real == null ? '' : 'л/100км'),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _KeyValue extends StatelessWidget {
  const _KeyValue(this.k, this.v);

  final String k;
  final String v;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Expanded(child: Text(k, style: const TextStyle(fontSize: 17, color: AppColors.textSecondary))),
            Text(v, style: const TextStyle(fontSize: 19, color: AppColors.textPrimary, fontFeatures: _tabular)),
          ],
        ),
      );
}

/// Refuel by amount paid: pick or type the sum, liters = sum / price.
class _FuelDialog extends StatefulWidget {
  const _FuelDialog({required this.price});

  /// Default price per liter from settings (0 = not set).
  final double price;

  @override
  State<_FuelDialog> createState() => _FuelDialogState();
}

class _FuelDialogState extends State<_FuelDialog> {
  static const _presets = [50000.0, 100000.0, 150000.0, 200000.0];

  final _sumCtl = TextEditingController();
  late final _priceCtl = TextEditingController(text: widget.price > 0 ? widget.price.round().toString() : '');
  bool _full = false;

  @override
  void dispose() {
    _sumCtl.dispose();
    _priceCtl.dispose();
    super.dispose();
  }

  double? _num(TextEditingController c) => double.tryParse(c.text.replaceAll(',', '.').replaceAll(' ', ''));

  void _pick(double sum) => setState(() => _sumCtl.text = sum.round().toString());

  @override
  Widget build(BuildContext context) {
    final sum = _num(_sumCtl);
    final price = _num(_priceCtl);
    final liters = sum != null && price != null && sum > 0 && price > 0 ? sum / price : null;

    return AlertDialog(
      title: const Text('Заправка', style: TextStyle(fontSize: 26)),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final p in _presets)
                    ChoiceChip(
                      label: Text(formatKm(p), style: const TextStyle(fontSize: 22, fontFeatures: _tabular)),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                      selected: sum == p,
                      onSelected: (_) => _pick(p),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              _numberField(_sumCtl, 'Сумма, сум', autofocus: widget.price > 0),
              const SizedBox(height: 16),
              _numberField(_priceCtl, 'Цена за литр, сум', autofocus: widget.price <= 0),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _full,
                onChanged: (v) => setState(() => _full = v),
                title: const Text('До полного бака', style: TextStyle(fontSize: 20)),
                subtitle: const Text('Иногда заливайте до полного — так считается реальный расход', style: TextStyle(fontSize: 15)),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  liters == null
                      ? (price == null || price <= 0 ? 'Укажите цену за литр' : 'Выберите сумму')
                      : '${formatKm(sum!)} / ${formatKm(price!)} = ${liters.toStringAsFixed(1)} л',
                  style: TextStyle(fontSize: 22, color: liters == null ? AppColors.textSecondary : AppColors.accent),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Отмена', style: TextStyle(fontSize: 20))),
        FilledButton(
          onPressed: liters == null || liters > 60
              ? null
              : () async {
                  await LogApi.addFuel(liters: liters, price: price!, full: _full);
                  if (context.mounted) Navigator.of(context).pop(true);
                },
          child: const Text('Сохранить', style: TextStyle(fontSize: 20)),
        ),
      ],
    );
  }

  Widget _numberField(TextEditingController c, String label, {bool autofocus = false}) => TextField(
        controller: c,
        autofocus: autofocus,
        keyboardType: TextInputType.number,
        style: const TextStyle(fontSize: 24, fontFeatures: _tabular),
        decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
        onChanged: (_) => setState(() {}),
      );
}

// ================================================================== 0-100

class _AccelTab extends ConsumerWidget {
  const _AccelTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final log = ref.watch(liveLogProvider);
    return _Loader<(double?, double?, List<AccelRun>)>(
      load: LogApi.accel,
      builder: (context, data, reload) {
        final (best100, best60, runs) = data;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              flex: 3,
              child: Panel(
                child: Column(
                  children: [
                    const Align(alignment: Alignment.centerLeft, child: Text('0–100 КМ/Ч', style: AppText.label)),
                    Expanded(
                      child: Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                switch (log.accelState) {
                                  'running' => (log.accelElapsed ?? 0).toStringAsFixed(1),
                                  _ => best100 == null ? '—' : best100.toStringAsFixed(2),
                                },
                                style: AppText.display.copyWith(
                                  fontSize: 150,
                                  color: log.accelState == 'running' ? AppColors.accent : AppColors.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                switch (log.accelState) {
                                  'running' => 'ЗАМЕР…',
                                  'armed' => 'ГОТОВ · ЛУЧШЕЕ, С',
                                  _ => 'ЛУЧШЕЕ, С',
                                },
                                style: AppText.label.copyWith(fontSize: 18),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Text(
                      'Замер автоматический: остановитесь, затем разгоняйтесь до 100.\n'
                      'Только на закрытой площадке. Время рассчитывается по OBD-скорости с интерполяцией.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 15, color: AppColors.textSecondary, height: 1.4),
                    ),
                    if (best60 != null) ...[
                      const SizedBox(height: 8),
                      Text('0–60: лучшее ${best60.toStringAsFixed(2)} с', style: const TextStyle(fontSize: 17, color: AppColors.textPrimary)),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              flex: 2,
              child: runs.isEmpty
                  ? const _Empty('Замеров пока нет')
                  : ListView.separated(
                      itemCount: runs.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (context, i) {
                        final r = runs[i];
                        final best = best100 != null && r.seconds == best100;
                        return Panel(
                          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                          glow: best ? AppColors.accent : null,
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${_date(r.ts)}  ${_time(r.ts)}',
                                  style: const TextStyle(fontSize: 17, color: AppColors.textSecondary),
                                ),
                              ),
                              Text(
                                '${r.seconds.toStringAsFixed(2)} с',
                                style: TextStyle(
                                  fontSize: 24,
                                  color: best ? AppColors.accent : AppColors.textPrimary,
                                  fontFeatures: _tabular,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }
}

// ================================================================== service

class _ServiceTab extends ConsumerWidget {
  const _ServiceTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return _Loader<(List<ServiceEntry>, OilTopUps)>(
      load: () async => (await LogApi.serviceList(), await LogApi.oilTopUps()),
      builder: (context, data, reload) {
        final (items, oil) = data;
        return ListView.separated(
        itemCount: items.length + 2,
        separatorBuilder: (_, __) => const SizedBox(height: 10),
        itemBuilder: (context, i) {
          // Oil consumption card right after the oil change item
          if (i == 1) return _OilTopUpPanel(oil: oil, reload: reload);
          if (i > 1) i--;
          if (i == items.length) {
            return const Padding(
              padding: EdgeInsets.all(8),
              child: Text(
                'Интервалы по регламенту UzAuto. Масло — для тяжёлых условий (город, пробки, жара > 32 °C): '
                '7 500 км или 6 мес., что наступит раньше. Нажмите на пункт, чтобы изменить интервал.',
                style: TextStyle(fontSize: 15, color: AppColors.textSecondary, height: 1.4),
              ),
            );
          }
          final s = items[i];
          final kmLeft = s.kmLeft;
          final daysLeft = s.daysLeft;
          final kmFraction = kmLeft == null ? null : (1 - kmLeft / s.intervalKm).clamp(0.0, 1.0);
          final overdue = (kmLeft != null && kmLeft < 0) || (daysLeft != null && daysLeft < 0);
          final soon = !overdue && ((kmLeft != null && kmLeft < s.intervalKm * 0.07) || (daysLeft != null && daysLeft < 14));
          final color = overdue ? AppColors.error : (soon ? AppColors.warning : AppColors.accent);

          return GestureDetector(
            onTap: () async {
              final changed = await showDialog<bool>(context: context, builder: (_) => _IntervalDialog(entry: s));
              if (changed == true) reload();
            },
            child: Panel(
              glow: overdue || soon ? color : null,
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(s.name, style: const TextStyle(fontSize: 21, color: AppColors.textPrimary)),
                        const SizedBox(height: 4),
                        Text(
                          s.lastOdo == null
                              ? 'каждые ${formatKm(s.intervalKm.toDouble())} км / ${s.intervalMonths} мес. · последняя замена не отмечена'
                              : 'каждые ${formatKm(s.intervalKm.toDouble())} км / ${s.intervalMonths} мес. · '
                                  'заменено на ${formatKm(s.lastOdo!)} км, ${s.lastDate == null ? '' : _date(s.lastDate!)}',
                          style: const TextStyle(fontSize: 15, color: AppColors.textSecondary),
                        ),
                        if (kmFraction != null) ...[
                          const SizedBox(height: 10),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: kmFraction,
                              minHeight: 6,
                              color: color,
                              backgroundColor: AppColors.glassBorder,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 24),
                  SizedBox(
                    width: 170,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          kmLeft == null ? '—' : '${formatKm(kmLeft)} км',
                          style: TextStyle(fontSize: 24, color: color, fontFeatures: _tabular),
                        ),
                        Text(
                          daysLeft == null ? '' : (daysLeft < 0 ? 'просрочено ${-daysLeft} дн.' : 'или $daysLeft дн.'),
                          style: const TextStyle(fontSize: 15, color: AppColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  OutlinedButton(
                    onPressed: () async {
                      if (await _confirm(context, '${s.name}: отметить замену сейчас?')) {
                        await LogApi.serviceDone(s.key);
                        reload();
                      }
                    },
                    style: OutlinedButton.styleFrom(minimumSize: const Size(140, 56)),
                    child: const Text('Заменено', style: TextStyle(fontSize: 18)),
                  ),
                ],
              ),
            ),
          );
        },
      );
      },
    );
  }
}

/// Oil top-ups since the last change; consumption vs the owner's manual norm (up to 0.6 L / 1000 km):
///   per1000 = Σ liters / km since change · 1000
class _OilTopUpPanel extends StatelessWidget {
  const _OilTopUpPanel({required this.oil, required this.reload});

  final OilTopUps oil;
  final VoidCallback reload;

  @override
  Widget build(BuildContext context) {
    final per1000 = oil.per1000;
    final high = per1000 != null && per1000 > oil.norm;
    final color = per1000 == null
        ? AppColors.textPrimary
        : high
            ? AppColors.error
            : per1000 > oil.norm * 0.7
                ? AppColors.warning
                : AppColors.ok;
    final detail = oil.km == null
        ? 'Отметьте замену масла — расход считается от неё'
        : oil.list.isEmpty
            ? 'Доливов не было за ${formatKm(oil.km!)} км после замены'
            : '${oil.liters.toStringAsFixed(2)} л за ${formatKm(oil.km!)} км · ${oil.list.length} долив.'
                '${per1000 == null ? ' · расход покажется после 500 км' : ''}';

    return Panel(
      glow: high ? AppColors.error : null,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Долив масла', style: TextStyle(fontSize: 21, color: AppColors.textPrimary)),
                const SizedBox(height: 4),
                Text(detail, style: const TextStyle(fontSize: 15, color: AppColors.textSecondary)),
                if (high) ...[
                  const SizedBox(height: 4),
                  const Text(
                    'Выше нормы: проверьте течи, маслосъёмные колпачки/кольца, вентиляцию картера',
                    style: TextStyle(fontSize: 15, color: AppColors.error),
                  ),
                ],
                if (oil.list.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final t in oil.list.reversed.take(6))
                        InputChip(
                          label: Text('${_date(t.ts)} · ${t.liters.toStringAsFixed(2)} л', style: const TextStyle(fontSize: 14)),
                          onDeleted: () async {
                            if (await _confirm(context, 'Удалить долив ${t.liters.toStringAsFixed(2)} л от ${_date(t.ts)}?')) {
                              await LogApi.deleteOilTopUp(t.ts);
                              reload();
                            }
                          },
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 24),
          SizedBox(
            width: 170,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  per1000 == null ? '—' : '${per1000.toStringAsFixed(2)} л',
                  style: TextStyle(fontSize: 24, color: color, fontFeatures: _tabular),
                ),
                Text(
                  'на 1000 км · норма до ${oil.norm.toStringAsFixed(1)}',
                  textAlign: TextAlign.end,
                  style: const TextStyle(fontSize: 15, color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          OutlinedButton(
            onPressed: () async {
              final liters = await askNumber(context, 'Сколько масла долили, л?');
              if (liters != null && liters > 0 && liters < 4) {
                await LogApi.addOilTopUp(liters);
                reload();
              }
            },
            style: OutlinedButton.styleFrom(minimumSize: const Size(140, 56)),
            child: const Text('Долил', style: TextStyle(fontSize: 18)),
          ),
        ],
      ),
    );
  }
}

class _IntervalDialog extends StatefulWidget {
  const _IntervalDialog({required this.entry});

  final ServiceEntry entry;

  @override
  State<_IntervalDialog> createState() => _IntervalDialogState();
}

class _IntervalDialogState extends State<_IntervalDialog> {
  late final _km = TextEditingController(text: '${widget.entry.intervalKm}');
  late final _months = TextEditingController(text: '${widget.entry.intervalMonths}');
  late final _lastOdo = TextEditingController(text: widget.entry.lastOdo?.round().toString() ?? '');

  @override
  void dispose() {
    _km.dispose();
    _months.dispose();
    _lastOdo.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    InputDecoration deco(String label) => InputDecoration(labelText: label, border: const OutlineInputBorder());
    return AlertDialog(
      title: Text(widget.entry.name, style: const TextStyle(fontSize: 24)),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: _km, keyboardType: TextInputType.number, style: const TextStyle(fontSize: 22), decoration: deco('Интервал, км')),
            const SizedBox(height: 16),
            TextField(controller: _months, keyboardType: TextInputType.number, style: const TextStyle(fontSize: 22), decoration: deco('Интервал, месяцев')),
            const SizedBox(height: 16),
            TextField(
              controller: _lastOdo,
              keyboardType: TextInputType.number,
              style: const TextStyle(fontSize: 22),
              decoration: deco('Последняя замена была на пробеге, км (необязательно)'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Отмена', style: TextStyle(fontSize: 20))),
        FilledButton(
          onPressed: () async {
            final km = int.tryParse(_km.text.trim());
            final months = int.tryParse(_months.text.trim());
            if (km != null && months != null && km > 0 && months > 0) {
              await LogApi.setServiceInterval(widget.entry.key, km, months);
            }
            final lastOdo = double.tryParse(_lastOdo.text.trim());
            if (lastOdo != null && lastOdo != widget.entry.lastOdo?.roundToDouble()) {
              await LogApi.serviceDone(widget.entry.key, odo: lastOdo);
            }
            if (context.mounted) Navigator.of(context).pop(true);
          },
          child: const Text('Сохранить', style: TextStyle(fontSize: 20)),
        ),
      ],
    );
  }
}

// ================================================================== dialogs

Future<bool> _confirm(BuildContext context, String text) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        content: Text(text, style: const TextStyle(fontSize: 22)),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Нет', style: TextStyle(fontSize: 20))),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Да', style: TextStyle(fontSize: 20))),
        ],
      ),
    ) ??
    false;

/// Simple numeric input dialog.
Future<double?> askNumber(BuildContext context, String title, {double? initial}) async {
  final c = TextEditingController(text: initial == null ? '' : initial.round().toString());
  final result = await showDialog<double>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title, style: const TextStyle(fontSize: 22)),
      content: SizedBox(
        width: 420,
        child: TextField(
          controller: c,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: const TextStyle(fontSize: 28),
          decoration: const InputDecoration(border: OutlineInputBorder()),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Отмена', style: TextStyle(fontSize: 20))),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(double.tryParse(c.text.replaceAll(',', '.').replaceAll(' ', ''))),
          child: const Text('Сохранить', style: TextStyle(fontSize: 20)),
        ),
      ],
    ),
  );
  return result;
}
