import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/utils/phone_utils.dart';

void main() {
  group('display', () {
    test('groups an Indian number after its dial code', () {
      expect(PhoneUtils.display('+917891084191'), '+91 78910 84191');
    });

    test('never shows a trunk prefix after the dial code', () {
      expect(PhoneUtils.display('+447911123456'), '+44 7911 123456');
      expect(PhoneUtils.display('+33612345678'), '+33 6 12 34 56 78');
      expect(PhoneUtils.display('+14155552671'), '+1 415-555-2671');
    });

    test('falls back to the stored text when it is not a valid number', () {
      expect(PhoneUtils.display('12'), '12');
      expect(PhoneUtils.display(null), '');
    });
  });
}
