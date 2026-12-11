import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/onboarding/oem_background.dart';

void main() {
  test('poco gets MIUI autostart first', () {
    final l = oemBackgroundIntents('Poco');
    expect(l.first, const OemIntent.component('com.miui.securitycenter', 'com.miui.permcenter.autostart.AutoStartManagementActivity'));
    expect(l.last.action, 'android.settings.APPLICATION_DETAILS_SETTINGS');
  });

  test('realme gets ColorOS startup first', () {
    expect(oemBackgroundIntents('realme').first.package, 'com.coloros.safecenter');
  });

  test('unknown gets app details', () {
    final l = oemBackgroundIntents('Pixel');
    expect(l, hasLength(1));
    expect(l.single.action, 'android.settings.APPLICATION_DETAILS_SETTINGS');
  });
}
