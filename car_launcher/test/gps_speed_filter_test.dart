import 'package:car_launcher/core/providers.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final t0 = DateTime(2026, 1, 1, 12);
  DateTime at(int s) => t0.add(Duration(seconds: s));

  double add(GpsSpeedFilter f, double kmh, int s, {double acc = 5, double speedAcc = 0.5}) =>
      f.add(kmh: kmh, accuracyM: acc, speedAccuracyMs: speedAcc, time: at(s));

  test('drift at a standstill stays 0 (start threshold 5 km/h)', () {
    final f = GpsSpeedFilter();
    expect(add(f, 3, 0), 0);
    expect(add(f, 4.5, 1), 0);
  });

  test('bad fix accuracy is shown as 0', () {
    final f = GpsSpeedFilter();
    expect(add(f, 40, 0, acc: 50), 0);
  });

  test('a single jump is held until the next fix confirms it', () {
    final f = GpsSpeedFilter();
    expect(add(f, 10, 0), 10);
    expect(add(f, 20, 1), 20);
    expect(add(f, 90, 2), 20, reason: '+70 km/h in 1 s is implausible');
    expect(add(f, 22, 3), 22, reason: 'the spike is dropped');
  });

  test('a real fast change is accepted once confirmed', () {
    final f = GpsSpeedFilter();
    add(f, 10, 0);
    expect(add(f, 40, 1), 10);
    expect(add(f, 42, 2), 42);
  });

  test('hysteresis: back to 0 only below 3 km/h', () {
    final f = GpsSpeedFilter();
    add(f, 10, 0);
    expect(add(f, 4, 1), 4);
    expect(add(f, 2, 2), 0);
  });
}
