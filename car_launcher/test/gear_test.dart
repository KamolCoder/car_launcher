import 'package:car_launcher/features/obd/gear.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('currentGear', () {
    // v = rpm · C · 0.06 / (i_gear · i_final), C = 1.8165 m, i_final = 3.905
    test('3rd gear: 3000 rpm at 67 km/h (i = 1.242)', () {
      expect(currentGear({'rpm': 3000, 'speed': 67}), 3);
    });

    test('1st gear: 2000 rpm at 16 km/h (i = 3.539)', () {
      expect(currentGear({'rpm': 2000, 'speed': 16}), 1);
    });

    test('no ratio within 10 % (clutch pressed) -> null', () {
      expect(currentGear({'rpm': 3000, 'speed': 30}), isNull);
    });

    test('standing or idling -> null', () {
      expect(currentGear({'rpm': 800, 'speed': 2}), isNull);
      expect(currentGear({'rpm': 600, 'speed': 20}), isNull);
      expect(currentGear({'speed': 50}), isNull);
    });
  });

  group('shouldUpshift', () {
    test('above 2800 rpm with a light throttle', () {
      expect(shouldUpshift({'rpm': 3000, 'throttle': 30}, 2), isTrue);
    });

    test('not under hard acceleration, not in the top gear', () {
      expect(shouldUpshift({'rpm': 3000, 'throttle': 80}, 2), isFalse);
      expect(shouldUpshift({'rpm': 3000, 'throttle': 30}, 5), isFalse);
      expect(shouldUpshift({'rpm': 2500, 'throttle': 30}, 2), isFalse);
    });
  });
}
