import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:saarthi_core/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tourist_safety/app/routes.dart';
import 'package:tourist_safety/app/theme/app_theme.dart';
import 'package:tourist_safety/core/net/connectivity_service.dart';
import 'package:tourist_safety/features/dev/dev_flags.dart';
import 'package:tourist_safety/features/dev/developer_page.dart';
import 'package:tourist_safety/features/guardian/guardian_providers.dart';
import 'package:tourist_safety/features/settings/about_card.dart';
import 'package:tourist_safety/features/settings/settings_screen.dart';
import 'package:tourist_safety/providers/sse_providers.dart';

import '../settings/fake_settings_device.dart';

class _FakeHost extends SaarthiCoreHostApi {
  DevFlags? sent;

  @override
  Future<void> setDevFlags(DevFlags flags) async => sent = flags;

  @override
  Future<LocationEstimate?> getLastEstimate() async => LocationEstimate(
        lat: 18.5204,
        lon: 73.8567,
        accuracyM: 1700,
        source: EstimateSource.cell,
        atMs: DateTime.now().subtract(const Duration(minutes: 3)).millisecondsSinceEpoch,
      );
}

Future<void> _pump(WidgetTester t, Widget screen) async {
  t.view.physicalSize = const Size(1080, 2400);
  t.view.devicePixelRatio = 2.75;
  addTearDown(t.view.reset);
  await t.pumpWidget(ProviderScope(
    overrides: [
      netStateProvider.overrideWith((ref) => Stream.value(NetState.initial)),
      guardianStatusProvider.overrideWith(
        (ref) => Stream.value(GuardianStatus(enabled: true, running: true, scannerEnabled: true, scannerActive: true)),
      ),
    ],
    child: MaterialApp(theme: buildTheme(Brightness.dark), home: screen),
  ));
  await t.pumpAndSettle();
}

void main() {
  late _FakeHost host;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    host = _FakeHost();
    SaarthiCore.hostApi = host;
  });
  tearDown(() => ConnectivityService.instance.forcedOffline = false);

  testWidgets('seven taps on the version reveal Developer', (t) async {
    final opened = <String>[];
    await _pump(t, SettingsScreen(device: FakeSettingsDevice(), onOpen: opened.add, developerAlwaysVisible: false));
    await t.scrollUntilVisible(find.text('About Saarthi'), 300);
    await Scrollable.ensureVisible(t.element(find.text('About Saarthi')), alignment: 0.5);
    await t.pumpAndSettle();
    expect(find.text('Developer'), findsNothing);

    for (var i = 0; i < 7; i++) {
      await t.tap(find.text('Version 1.2.3 (45)'));
      await t.pump(const Duration(milliseconds: 100));
    }
    await t.pumpAndSettle();
    expect(find.byType(AboutCard), findsNothing, reason: 'tapping the version counts; it does not open About');

    await t.scrollUntilVisible(find.text('Developer'), 300);
    await Scrollable.ensureVisible(t.element(find.text('Developer')), alignment: 0.5);
    await t.pumpAndSettle();
    await t.tap(find.text('Developer'));
    expect(opened, [Routes.settingsDeveloper]);
    expect((await SharedPreferences.getInstance()).getBool('dev_unlocked'), isTrue);
  });

  testWidgets('Developer is listed from the start once unlocked', (t) async {
    SharedPreferences.setMockInitialValues({'dev_unlocked': true});
    await _pump(t, SettingsScreen(device: FakeSettingsDevice(), onOpen: (_) {}, developerAlwaysVisible: false));
    await t.scrollUntilVisible(find.text('Developer'), 300);
    expect(find.text('Developer'), findsOneWidget);
  });

  testWidgets('toggling Act offline calls set with actOffline true', (t) async {
    final svc = DevFlagsService.forTest();
    await _pump(t, DeveloperPage(service: svc));
    await t.tap(find.text('Act offline'));
    await t.pumpAndSettle();
    expect(svc.current.actOffline, isTrue);
    expect(host.sent?.actOffline, isTrue);
    expect(ConnectivityService.instance.forcedOffline, isTrue);
  });

  testWidgets('relay mode switches between members only and courier', (t) async {
    final svc = DevFlagsService.forTest();
    await _pump(t, DeveloperPage(service: svc));
    expect(svc.current.courierMode, isFalse);
    await t.tap(find.text('Courier'));
    await t.pumpAndSettle();
    expect(svc.current.courierMode, isTrue);
    await t.tap(find.text('Members only'));
    await t.pumpAndSettle();
    expect(svc.current.courierMode, isFalse);
  });

  testWidgets('cell estimate shows its source, radius and age', (t) async {
    await _pump(t, DeveloperPage(service: DevFlagsService.forTest()));
    await t.scrollUntilVisible(find.textContaining('±1.7 km'), 300);
    expect(find.textContaining('Cell towers'), findsOneWidget);
    expect(find.textContaining('3 min ago'), findsOneWidget);
  });
}
