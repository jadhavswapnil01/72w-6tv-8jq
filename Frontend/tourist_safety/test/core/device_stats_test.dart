import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/core/device/device_stats.dart';

const _gib = 1 << 30;


void main() {
  group('nominalRamGb: what the phone was sold as, from what Android reports', () {
    test('a 6 GB phone reports ~5.6 GB usable', () => expect(nominalRamGb(5600000000), 6));
    test('an 8 GB phone reports ~7.4 GiB', () => expect(nominalRamGb((7.4 * _gib).round()), 8));
    test('a 4 GB phone reports ~3.6 GiB', () => expect(nominalRamGb((3.6 * _gib).round()), 4));
    test('exact sizes stay', () => expect(nominalRamGb(12 * _gib), 12));
    test('beyond the table rounds up to a whole GB', () => expect(nominalRamGb((40.2 * _gib).round()), 41));
  });

  test('gib converts bytes', () => expect(gib(3 * _gib ~/ 2), 1.5));

  group('batteryAdvice', () {
    test('charging wins over a low level', () {
      final a = batteryAdvice(12, charging: true);
      expect(a.level, BatteryLevel.charging);
      expect(a.text, '12% - Charging');
    });
    test('15% or less is critical', () {
      expect(batteryAdvice(15, charging: false).level, BatteryLevel.critical);
      expect(batteryAdvice(15, charging: false).text, '15% - Charge soon');
    });
    test('16-30% is low', () => expect(batteryAdvice(30, charging: false).level, BatteryLevel.low));
    test('above 30% is fine', () {
      final a = batteryAdvice(64, charging: false);
      expect(a.level, BatteryLevel.ok);
      expect(a.text, '64%');
      expect(a.fraction, closeTo(0.64, 1e-9));
    });
    test('unknown (-1) says so', () {
      final a = batteryAdvice(-1, charging: false);
      expect(a.level, BatteryLevel.unknown);
      expect(a.text, 'Unknown');
      expect(a.fraction, 0);
    });
  });

}
