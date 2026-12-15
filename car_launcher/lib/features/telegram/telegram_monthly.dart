import '../../core/platform/native_bridge.dart';
import '../home/home_cards.dart' show formatKm;
import '../journal/journal_page.dart' show priceAt;
import 'telegram_api.dart';

/// Totals of one calendar month from the logbook.
///   km, liters = Σ per-day values (computed from OBD);  L/100 = liters / km · 100
///   fuel cost  = Σ day liters · price of the last refuel before that day (else the price setting)
///   cost / km  = fuel cost / km;  paid = Σ refuel liters · refuel price
class MonthTotals {
  const MonthTotals({
    required this.month,
    required this.km,
    required this.liters,
    required this.seconds,
    required this.fuelCost,
    required this.paid,
    required this.refuels,
  });

  /// First day of the month.
  final DateTime month;
  final double km;
  final double liters;
  final double seconds;
  final double fuelCost;
  final double paid;
  final int refuels;

  double? get per100 => km >= 1 ? liters / km * 100 : null;
  double? get costPerKm => km >= 1 && fuelCost > 0 ? fuelCost / km : null;

  static MonthTotals of(DateTime month, List<DailyEntry> days, List<FuelEntry> fuel, double priceFallback) {
    final from = DateTime(month.year, month.month);
    final to = DateTime(month.year, month.month + 1);
    bool inMonth(DateTime t) => !t.isBefore(from) && t.isBefore(to);
    var km = 0.0, liters = 0.0, seconds = 0.0, cost = 0.0;
    for (final d in days.where((d) => inMonth(d.day))) {
      km += d.km;
      liters += d.liters;
      seconds += d.seconds;
      cost += d.liters * priceAt(d.day.add(const Duration(hours: 23)), fuel, priceFallback);
    }
    final refuels = fuel.where((f) => inMonth(f.ts)).toList();
    return MonthTotals(
      month: from,
      km: km,
      liters: liters,
      seconds: seconds,
      fuelCost: cost,
      paid: refuels.fold(0.0, (a, f) => a + f.liters * f.price),
      refuels: refuels.length,
    );
  }
}

const _months = [
  'январь', 'февраль', 'март', 'апрель', 'май', 'июнь',
  'июль', 'август', 'сентябрь', 'октябрь', 'ноябрь', 'декабрь',
];

/// Telegram HTML: the month, and the change vs the month before (Δ% = (now − before) / before · 100).
String buildMonthlyReport(MonthTotals m, MonthTotals? before) {
  String delta(double now, double? prev) {
    if (prev == null || prev <= 0) return '';
    final p = ((now - prev) / prev * 100).round();
    return p == 0 ? ' <i>(как в прошлом месяце)</i>' : ' <i>(${p > 0 ? '+' : '−'}${p.abs()} %)</i>';
  }

  final b = StringBuffer()
    ..writeln('📊 <b>Incar · ${_months[m.month.month - 1]} ${m.month.year}</b>')
    ..writeln()
    ..writeln('🛣 Пробег: <b>${formatKm(m.km)} км</b>${delta(m.km, before?.km)}')
    ..writeln('⏱ За рулём: ${(m.seconds / 3600).toStringAsFixed(1)} ч');
  final per100 = m.per100;
  if (m.liters > 0) {
    b.writeln('⛽️ Топливо: ${m.liters.toStringAsFixed(1)} л'
        '${per100 == null ? '' : ' · <b>${per100.toStringAsFixed(1)} л/100 км</b>'}'
        '${per100 != null && before?.per100 != null ? delta(per100, before!.per100) : ''}');
  }
  if (m.fuelCost > 0) {
    b.writeln('💰 Расход на топливо: <b>${formatKm(m.fuelCost)} сум</b>${delta(m.fuelCost, before?.fuelCost)}');
  }
  final ckm = m.costPerKm;
  if (ckm != null) b.writeln('📏 Цена километра: <b>${formatKm(ckm)} сум</b>');
  if (m.refuels > 0) b.writeln('🧾 Заправок: ${m.refuels}, оплачено ${formatKm(m.paid)} сум');
  return b.toString().trimRight();
}

abstract final class MonthlyReport {
  /// The previous month, once (setting tgMonthly = "YYYY-MM" of the last sent month).
  static Future<void> sendIfDue({DateTime? now}) async {
    try {
      final t = now ?? DateTime.now();
      final settings = await LogApi.settings();
      if (settings.tgToken == null) return;
      final month = DateTime(t.year, t.month - 1);
      final key = '${month.year}-${month.month.toString().padLeft(2, '0')}';
      if (settings.tgMonthly == key) return;

      final days = await LogApi.dailyList(t.difference(DateTime(t.year, t.month - 2)).inDays + 1);
      final fuel = await LogApi.fuelList();
      final m = MonthTotals.of(month, days, fuel, settings.fuelPrice);
      if (m.km >= 1) {
        final before = MonthTotals.of(DateTime(month.year, month.month - 1), days, fuel, settings.fuelPrice);
        await TelegramApi.sendOrQueue(buildMonthlyReport(m, before.km >= 1 ? before : null));
      }
      await LogApi.setSetting('tgMonthly', key);
    } catch (_) {
      // Next chance (the internet coming back, app restart)
    }
  }
}
