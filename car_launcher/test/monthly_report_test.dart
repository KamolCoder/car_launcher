import 'package:car_launcher/core/platform/native_bridge.dart';
import 'package:car_launcher/features/telegram/telegram_monthly.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final days = [
    DailyEntry(DateTime(2026, 10, 30), 100, 6, 7200),
    DailyEntry(DateTime(2026, 11, 2), 300, 18, 14400),
    DailyEntry(DateTime(2026, 11, 20), 200, 12, 7200),
    DailyEntry(DateTime(2026, 12, 1), 50, 3, 3600),
  ];
  FuelEntry refuel(DateTime ts, double liters, double price) => FuelEntry(
        id: ts.millisecondsSinceEpoch,
        ts: ts,
        odo: 0,
        liters: liters,
        price: price,
        full: true,
        real: null,
      );

  test('totals of one month and cost per km', () {
    // Price 10 000 until Nov 10, then 11 000: 18 L · 10 000 + 12 L · 11 000 = 312 000
    final fuel = [refuel(DateTime(2026, 10, 1), 30, 10000), refuel(DateTime(2026, 11, 10), 20, 11000)];
    final m = MonthTotals.of(DateTime(2026, 11), days, fuel, 9000);
    expect(m.km, 500);
    expect(m.liters, 30);
    expect(m.per100, closeTo(6.0, 1e-9)); // 30 / 500 · 100
    expect(m.fuelCost, 312000);
    expect(m.costPerKm, closeTo(624, 1e-9)); // 312 000 / 500
    expect(m.refuels, 1);
    expect(m.paid, 220000); // 20 · 11 000
    expect(m.seconds, 21600);
  });

  test('report shows the change vs the month before', () {
    final m = MonthTotals.of(DateTime(2026, 11), days, const [], 10000);
    final before = MonthTotals.of(DateTime(2026, 10), days, const [], 10000);
    final text = buildMonthlyReport(m, before);
    expect(text, contains('ноябрь 2026'));
    expect(text, contains('+400 %')); // (500 − 100) / 100 · 100
    expect(text, contains('6.0 л/100 км'));
  });
}
