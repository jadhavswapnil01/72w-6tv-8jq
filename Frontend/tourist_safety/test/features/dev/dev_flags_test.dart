import 'package:flutter_test/flutter_test.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:saarthi_core/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tourist_safety/core/net/connectivity_service.dart';
import 'package:tourist_safety/features/dev/dev_flags.dart';

class _FakeHost extends SaarthiCoreHostApi {
  DevFlags? sent;

  @override
  Future<void> setDevFlags(DevFlags flags) async => sent = flags;
}

DevFlags flags({bool actOffline = false, bool courier = false}) =>
    DevFlags(actOffline: actOffline, courierMode: courier, connectionlessOnly: false, radioOverlay: false);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _FakeHost host;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    host = _FakeHost();
    SaarthiCore.hostApi = host;
    ConnectivityService.instance.forcedOffline = false;
  });

  test('set persists, mirrors to native and forces the app offline', () async {
    final svc = DevFlagsService.forTest();
    await svc.set(flags(actOffline: true, courier: true));
    expect(svc.flags.value.actOffline, isTrue);
    expect(host.sent?.courierMode, isTrue);
    expect(ConnectivityService.instance.forcedOffline, isTrue);

    final reloaded = DevFlagsService.forTest();
    await reloaded.load();
    expect(reloaded.flags.value.actOffline, isTrue);
    expect(reloaded.flags.value.courierMode, isTrue);
  });

  test('load with nothing stored is all off and does not force offline', () async {
    final svc = DevFlagsService.forTest();
    await svc.load();
    expect(svc.flags.value.actOffline, isFalse);
    expect(ConnectivityService.instance.forcedOffline, isFalse);
  });
}
