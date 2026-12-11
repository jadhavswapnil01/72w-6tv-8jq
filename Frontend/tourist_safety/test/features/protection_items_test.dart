import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/core/permissions/permission_orchestrator.dart';
import 'package:tourist_safety/features/onboarding/protection_items.dart';

void main() {
  group('actionFor', () {
    test('done needs offer nothing', () {
      expect(actionFor(Need.location, NeedState.granted, locationGranted: true), NeedAction.none);
      expect(actionFor(Need.autostart, NeedState.checked, locationGranted: true), NeedAction.none);
    });

    test('a denied dialog permission is allowed in place; a blocked one needs settings', () {
      expect(actionFor(Need.location, NeedState.denied, locationGranted: false), NeedAction.allow);
      expect(actionFor(Need.location, NeedState.blocked, locationGranted: false), NeedAction.openSettings);
      expect(actionFor(Need.nearby, NeedState.denied, locationGranted: false), NeedAction.allow);
    });

    test('background location waits for location', () {
      expect(actionFor(Need.backgroundLocation, NeedState.denied, locationGranted: false), NeedAction.waitForLocation);
      expect(actionFor(Need.backgroundLocation, NeedState.denied, locationGranted: true), NeedAction.allow);
      expect(actionFor(Need.backgroundLocation, NeedState.blocked, locationGranted: true), NeedAction.openSettings);
    });

    test('switches and OEM screens open settings', () {
      expect(actionFor(Need.batteryOptimization, NeedState.denied, locationGranted: true), NeedAction.openSettings);
      expect(actionFor(Need.locationServices, NeedState.denied, locationGranted: true), NeedAction.turnOn);
      expect(actionFor(Need.autostart, NeedState.unchecked, locationGranted: true), NeedAction.openSettings);
    });
  });

  test('every need has plain copy (no emojis)', () {
    final emoji = RegExp(r'[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{FE0F}]', unicode: true);
    for (final need in Need.values) {
      final copy = needCopy(need);
      expect(copy.title, isNotEmpty, reason: need.name);
      expect(copy.body, isNotEmpty, reason: need.name);
      expect(emoji.hasMatch(copy.title + copy.body), isFalse, reason: need.name);
    }
  });
}
