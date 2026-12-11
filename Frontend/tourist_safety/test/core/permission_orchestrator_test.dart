import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/core/permissions/permission_orchestrator.dart';
import 'package:tourist_safety/core/push/fcm_token_sync.dart';

class MemoryStore implements StringStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

class FakePlatform implements PermissionPlatform {
  FakePlatform(this.profile, [Map<Need, NeedState>? states]) : states = states ?? {};

  final DeviceProfile profile;
  final Map<Need, NeedState> states;
  final requests = <List<Need>>[];
  final opened = <Need>[];

  /// What a request does to each asked need (default: the user allows it).
  NeedState Function(Need need) answer = (_) => NeedState.granted;

  @override
  Future<DeviceProfile> device() async => profile;

  @override
  Future<NeedState> state(Need need) async => states[need] ?? NeedState.denied;

  @override
  Future<void> request(List<Need> needs) async {
    requests.add(List.of(needs));
    for (final n in needs) {
      states[n] = answer(n);
    }
  }

  @override
  Future<bool> openSettings(Need need) async {
    opened.add(need);
    return true;
  }

  @override
  Future<bool> promptDeviceLocation() async => false;
}

const xiaomi13 = DeviceProfile(sdkInt: 33, manufacturer: 'Xiaomi');
const pixelOreo = DeviceProfile(sdkInt: 27, manufacturer: 'Google');

void main() {
  group('needsFor', () {
    test('guardian on Android 13 Xiaomi: everything, in asking order', () {
      expect(needsFor(Feature.guardian, xiaomi13), [
        Need.notifications,
        Need.location,
        Need.locationServices,
        Need.activity,
        Need.backgroundLocation,
        Need.batteryOptimization,
        Need.autostart,
      ]);
    });

    test('guardian on Android 8.1 Pixel: no notification, activity or background permission, no autostart screen', () {
      expect(needsFor(Feature.guardian, pixelOreo), [Need.location, Need.locationServices, Need.batteryOptimization]);
    });

    test('activity and background location start at Android 10, notifications at 13', () {
      final q = needsFor(Feature.guardian, const DeviceProfile(sdkInt: 29, manufacturer: 'Google'));
      expect(q, containsAll([Need.activity, Need.backgroundLocation]));
      expect(q, isNot(contains(Need.notifications)));
      final p = needsFor(Feature.guardian, const DeviceProfile(sdkInt: 28, manufacturer: 'Google'));
      expect(p, isNot(contains(Need.activity)));
      expect(p, isNot(contains(Need.backgroundLocation)));
    });

    test('mesh needs nearby devices on Android 12+, location before', () {
      expect(needsFor(Feature.mesh, const DeviceProfile(sdkInt: 31, manufacturer: 'Google')), [Need.nearby]);
      expect(needsFor(Feature.mesh, const DeviceProfile(sdkInt: 30, manufacturer: 'Google')), [Need.location]);
      expect(needsFor(Feature.mesh, xiaomi13), [Need.notifications, Need.nearby]);
    });

    test('notifications only ask on Android 13+', () {
      expect(needsFor(Feature.notifications, xiaomi13), [Need.notifications]);
      expect(needsFor(Feature.notifications, pixelOreo), isEmpty);
    });

    test('autostart screens exist on the OEMs that kill background apps', () {
      for (final m in ['Xiaomi', 'Redmi', 'POCO', 'OPPO', 'realme', 'vivo', 'OnePlus', 'HUAWEI', 'HONOR', 'samsung']) {
        expect(hasAutostartScreen(m), isTrue, reason: m);
      }
      for (final m in ['Google', 'motorola', 'Nothing', '']) {
        expect(hasAutostartScreen(m), isFalse, reason: m);
      }
    });
  });

  group('orchestrator', () {
    late MemoryStore store;
    setUp(() => store = MemoryStore());

    test('ensure asks every missing dialog permission in one go and nothing that leaves the app', () async {
      final platform = FakePlatform(xiaomi13, {Need.notifications: NeedState.granted});
      final report = await PermissionOrchestrator(platform: platform, store: store).ensure(Feature.guardian);
      expect(platform.requests, [
        [Need.location, Need.activity],
      ]);
      expect(platform.opened, isEmpty);
      expect(report.states[Need.location], NeedState.granted);
      expect(report.states[Need.backgroundLocation], NeedState.denied);
      expect(report.states[Need.autostart], NeedState.unchecked);
      expect(report.ready, isTrue);
    });

    test('ensure never asks again for what the user blocked', () async {
      final platform = FakePlatform(xiaomi13, {Need.location: NeedState.blocked});
      final report = await PermissionOrchestrator(platform: platform, store: store).ensure(Feature.guardian);
      expect(platform.requests.single, [Need.notifications, Need.activity]);
      expect(report.ready, isFalse);
      expect(report.missing, contains(Need.location));
    });

    test('ensure with everything granted asks nothing', () async {
      final platform = FakePlatform(pixelOreo, {
        Need.location: NeedState.granted,
        Need.locationServices: NeedState.granted,
        Need.batteryOptimization: NeedState.granted,
      });
      final report = await PermissionOrchestrator(platform: platform, store: store).ensure(Feature.guardian);
      expect(platform.requests, isEmpty);
      expect(report.missing, isEmpty);
    });

    test('ready depends only on the required permission of the feature', () async {
      final platform = FakePlatform(xiaomi13)..answer = (_) => NeedState.denied;
      final o = PermissionOrchestrator(platform: platform, store: store);
      expect((await o.report(Feature.guardian)).ready, isFalse);
      platform.states[Need.location] = NeedState.granted;
      expect((await o.report(Feature.guardian)).ready, isTrue);
      expect((await o.report(Feature.mesh)).ready, isFalse);
      platform.states[Need.nearby] = NeedState.granted;
      expect((await o.report(Feature.mesh)).ready, isTrue);
    });

    test('fixing a blocked permission opens its settings instead of asking', () async {
      final platform = FakePlatform(xiaomi13, {Need.location: NeedState.blocked});
      await PermissionOrchestrator(platform: platform, store: store).fix(Feature.guardian, Need.location);
      expect(platform.requests, isEmpty);
      expect(platform.opened, [Need.location]);
    });

    test('background location is asked alone, and only once location is allowed', () async {
      final platform = FakePlatform(xiaomi13);
      final o = PermissionOrchestrator(platform: platform, store: store);
      await o.fix(Feature.guardian, Need.backgroundLocation);
      expect(platform.requests, isEmpty);
      platform.states[Need.location] = NeedState.granted;
      await o.fix(Feature.guardian, Need.backgroundLocation);
      expect(platform.requests, [
        [Need.backgroundLocation],
      ]);
    });

    test('battery and location services open their system screens', () async {
      final platform = FakePlatform(xiaomi13);
      final o = PermissionOrchestrator(platform: platform, store: store);
      await o.fix(Feature.guardian, Need.batteryOptimization);
      await o.fix(Feature.guardian, Need.locationServices);
      expect(platform.opened, [Need.batteryOptimization, Need.locationServices]);
      expect(platform.requests, isEmpty);
    });

    test('autostart cannot be read, so opening its screen marks it checked for good', () async {
      final platform = FakePlatform(xiaomi13);
      final report = await PermissionOrchestrator(platform: platform, store: store).fix(Feature.guardian, Need.autostart);
      expect(platform.opened, [Need.autostart]);
      expect(report.states[Need.autostart], NeedState.checked);
      final later = await PermissionOrchestrator(platform: FakePlatform(xiaomi13), store: store).report(Feature.guardian);
      expect(later.states[Need.autostart], NeedState.checked);
      expect(later.missing, isNot(contains(Need.autostart)));
    });

    test('a denied dialog permission is asked again on its own', () async {
      final platform = FakePlatform(xiaomi13);
      await PermissionOrchestrator(platform: platform, store: store).fix(Feature.guardian, Need.activity);
      expect(platform.requests, [
        [Need.activity],
      ]);
    });

    test('several features merge into one list without repeats', () async {
      final platform = FakePlatform(const DeviceProfile(sdkInt: 30, manufacturer: 'Google'));
      final report = await PermissionOrchestrator(platform: platform, store: store).reportAll([Feature.guardian, Feature.mesh]);
      expect(report.states.keys.where((n) => n == Need.location), hasLength(1));
    });
  });
}
