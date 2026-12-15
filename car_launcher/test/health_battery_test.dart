import 'package:car_launcher/core/platform/native_bridge.dart';
import 'package:car_launcher/features/health/health_rules.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final t0 = DateTime(2026, 10, 1);

  group('crankTrendItem', () {
    List<CrankPoint> history(List<double> volts, {int everyDays = 4, double? coolant = 20}) => [
          for (var i = 0; i < volts.length; i++) CrankPoint(t0.add(Duration(days: i * everyDays)), volts[i], coolant),
        ];

    test('needs 6 starts over 14 days', () {
      expect(crankTrendItem(history([10, 10, 10, 10, 10])), isNull);
      expect(crankTrendItem(history([10, 10, 10, 10, 10, 10], everyDays: 2)), isNull);
    });

    test('stable battery is ok', () {
      final item = crankTrendItem(history([10.2, 10.1, 10.2, 10.2, 10.1, 10.2]))!;
      expect(item.status, HealthStatus.ok);
      expect(item.value, 'стабильно');
    });

    test('drop of 0.4 V is a warning, 0.7 V is bad', () {
      expect(crankTrendItem(history([10.2, 10.2, 10.2, 9.8, 9.8, 9.8]))!.status, HealthStatus.warn);
      expect(crankTrendItem(history([10.2, 10.2, 10.2, 9.5, 9.5, 9.5]))!.status, HealthStatus.bad);
    });

    test('a colder morning is not counted as wear (temperature norm)', () {
      // crankLimitV(20 °C) = 9.3, crankLimitV(-7 °C) = 8.6: 0.7 V lower limit
      final h = [
        for (var i = 0; i < 3; i++) CrankPoint(t0.add(Duration(days: i * 4)), 10.2, 20),
        for (var i = 3; i < 6; i++) CrankPoint(t0.add(Duration(days: i * 4)), 9.5, -7),
      ];
      expect(crankTrendItem(h)!.status, HealthStatus.ok);
    });
  });

  group('parkItem', () {
    test('thresholds 12.3 / 12.1 V on the last overnight start', () {
      expect(parkItem(const []), isNull);
      expect(parkItem([ParkPoint(t0, 12.45, 10)])!.status, HealthStatus.ok);
      expect(parkItem([ParkPoint(t0, 12.2, 10)])!.status, HealthStatus.warn);
      expect(parkItem([ParkPoint(t0, 12.0, 60)])!.status, HealthStatus.bad);
    });
  });
}
