import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:tourist_safety/app/theme/app_theme.dart';
import 'package:tourist_safety/core/net/connectivity_service.dart';
import 'package:tourist_safety/features/guardian/guardian_providers.dart';
import 'package:tourist_safety/features/settings/safety_settings_screen.dart';
import 'package:tourist_safety/features/settings/settings_screen.dart';
import 'package:tourist_safety/features/settings/storage_settings_screen.dart';
import 'package:tourist_safety/features/settings/tracking_presets.dart';
import 'package:tourist_safety/providers/sse_providers.dart';

import 'fake_settings_device.dart';

GuardianStatus guardian({bool on = true, bool scanner = true}) =>
    GuardianStatus(enabled: on, running: on, scannerEnabled: scanner, scannerActive: on && scanner);

/// Scrolls [f] to the middle of the screen (the top edge is under the floating top bar).
Future<void> reveal(WidgetTester t, Finder f, {bool up = false}) async {
  await t.scrollUntilVisible(f, up ? -150 : 150, scrollable: find.byType(Scrollable).first);
  await Scrollable.ensureVisible(t.element(f), alignment: 0.5);
  await t.pumpAndSettle();
}

Future<void> pump(WidgetTester t, Widget screen, {GuardianStatus? status}) async {
  t.view.physicalSize = const Size(1080, 2400);
  t.view.devicePixelRatio = 2.75;
  addTearDown(t.view.reset);
  await t.pumpWidget(ProviderScope(
    overrides: [
      netStateProvider.overrideWith((ref) => Stream.value(NetState.initial)),
      guardianStatusProvider.overrideWith((ref) => Stream.value(status ?? guardian())),
    ],
    child: MaterialApp(theme: buildTheme(Brightness.dark), home: screen),
  ));
  await t.pumpAndSettle();
}

void main() {
  group('settings', () {
    testWidgets('every area is listed and says where it stands', (t) async {
      final device = FakeSettingsDevice();
      await pump(t, SettingsScreen(device: device, onOpen: (_) {}));
      expect(find.text('Safety & tracking'), findsOneWidget);
      expect(find.text('Balanced · protection on'), findsOneWidget);
      expect(find.text('Emergency mesh'), findsOneWidget);
      expect(find.text('Notifications'), findsOneWidget);
      expect(find.text('Allowed'), findsOneWidget);
      expect(find.text('Offline assistant'), findsOneWidget);
      expect(find.text('LFM2.5 230M'), findsOneWidget);
      // The list builds only what is near the screen, so each row below the fold is scrolled to, from either side.
      for (final text in ['Storage & data', '351 MB used', 'Permissions & battery', 'Version 1.2.3 (45)']) {
        final f = find.text(text);
        if (f.evaluate().isEmpty) {
          try {
            await t.scrollUntilVisible(f, 300);
          } catch (_) {
            await t.scrollUntilVisible(f, -300);
          }
        }
        expect(f, findsOneWidget, reason: text);
      }
    });

    testWidgets('a tap opens the area; notifications open the phone settings', (t) async {
      final device = FakeSettingsDevice()..notifications = false;
      final opened = <String>[];
      await pump(t, SettingsScreen(device: device, onOpen: opened.add));
      expect(find.text('Off. Alerts and SOS from your group will not reach you'), findsOneWidget);
      await t.tap(find.text('Safety & tracking'));
      await t.tap(find.text('Offline assistant'));
      await t.tap(find.text('Notifications'));
      await t.pumpAndSettle();
      expect(opened, ['/settings/safety', '/models']);
      expect(device.openedNotifications, 1);
    });

    testWidgets('the mesh switch turns listening for nearby SOS off', (t) async {
      final device = FakeSettingsDevice();
      await pump(t, SettingsScreen(device: device, onOpen: (_) {}));
      await t.tap(find.byKey(const ValueKey('mesh-switch')));
      await t.pumpAndSettle();
      expect(device.scanner, [false]);
    });
  });

  group('safety & tracking', () {
    testWidgets('the mode in use is selected; choosing another saves its values', (t) async {
      final device = FakeSettingsDevice();
      await pump(t, SafetySettingsScreen(device: device));
      expect(find.text(modeHint(TrackingMode.balanced)), findsOneWidget);
      // The Protection group above grows with its rows; bring the chooser into view before tapping it.
      await reveal(t, find.text('Precise'));
      await t.tap(find.text('Precise'));
      await t.pumpAndSettle();
      final p = device.saved.single;
      expect((p.mode, p.distanceMultiplier, p.stalenessMultiplier), (TrackingMode.precise, 0.5, 0.5));
      expect(find.text(modeHint(TrackingMode.precise)), findsOneWidget);
    });

    testWidgets('a moved slider is saved as a custom setting', (t) async {
      final device = FakeSettingsDevice();
      await pump(t, SafetySettingsScreen(device: device));
      await t.tap(find.text('Advanced'));
      await t.pumpAndSettle();
      expect(find.text('Check again after moving 1 km'), findsOneWidget);
      await t.drag(find.byKey(const ValueKey('distance-slider')), const Offset(200, 0));
      await t.pumpAndSettle();
      expect(device.saved.last.distanceMultiplier, greaterThan(1.0));
      expect(device.saved.last.stalenessMultiplier, 1.0);
      expect(find.text('Custom'), findsOneWidget);
    });

    testWidgets('protection can be paused here', (t) async {
      final device = FakeSettingsDevice();
      await pump(t, SafetySettingsScreen(device: device));
      await t.tap(find.byKey(const ValueKey('protection-switch')));
      await t.pumpAndSettle();
      expect(device.protection, [false]);
    });
  });

  group('storage & data', () {
    testWidgets('real usage by part, and the phone space left', (t) async {
      await pump(t, StorageSettingsScreen(device: FakeSettingsDevice(), onOpen: (_) {}));
      expect(find.text('351 MB'), findsOneWidget);
      expect(find.text('20 GB free of 128 GB on this phone'), findsOneWidget);
      expect(find.text('Offline assistant'), findsOneWidget);
      expect(find.text('340 MB'), findsOneWidget);
      expect(find.text('City guides'), findsOneWidget);
    });

    testWidgets('the bar shows each part in proportion, and every part has room for its name', (t) async {
      await pump(t, StorageSettingsScreen(device: FakeSettingsDevice(), onOpen: (_) {}));
      final assistant = t.getSize(find.byKey(const ValueKey('storage-bar-assistant')));
      final guides = t.getSize(find.byKey(const ValueKey('storage-bar-guides')));
      expect(assistant.height, greaterThan(0));
      expect(assistant.width, greaterThan(guides.width * 10));
      for (final (label, action) in [('Offline assistant', 'Manage models'), ('Cache', 'Clear cache')]) {
        await reveal(t, find.text(action));
        expect(t.getRect(find.text(action)).top, greaterThan(t.getRect(find.text(label)).bottom),
            reason: '$action sits under the description, leaving $label the width of the row');
      }
    });

    testWidgets('clearing the cache says what it freed and updates the numbers', (t) async {
      final device = FakeSettingsDevice();
      await pump(t, StorageSettingsScreen(device: device, onOpen: (_) {}));
      await reveal(t, find.text('Clear cache'));
      await t.tap(find.text('Clear cache'));
      await t.pumpAndSettle();
      expect(device.cleared, 1);
      expect(find.text('Freed 7 MB'), findsOneWidget);
      await reveal(t, find.text('344 MB'), up: true);
      expect(find.text('344 MB'), findsOneWidget);
    });

    testWidgets('offline models can be held for Wi-Fi; the phone Data Saver is mentioned when on', (t) async {
      final device = FakeSettingsDevice()..dataSaver = true;
      final opened = <String>[];
      await pump(t, StorageSettingsScreen(device: device, onOpen: opened.add));
      await reveal(t, find.byKey(const ValueKey('wifi-only-switch')));
      expect(find.textContaining('Data Saver is on'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('wifi-only-switch')));
      await t.pumpAndSettle();
      expect(device.wifiOnly, isTrue);
      await reveal(t, find.text('Manage models'), up: true);
      await t.tap(find.text('Manage models'));
      expect(opened, ['/models']);
    });
  });
}
