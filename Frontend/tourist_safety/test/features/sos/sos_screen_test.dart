import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:tourist_safety/app/theme/app_theme.dart';
import 'package:tourist_safety/features/sos/sos_controller.dart';
import 'package:tourist_safety/features/sos/sos_hold_button.dart';
import 'package:tourist_safety/features/sos/sos_screen.dart';

class _NoHaptics implements SosHaptics {
  @override
  void holding() {}

  @override
  void released() {}

  @override
  void sent() {}
}

void main() {
  late List<String> calls;
  late DateTime now;
  late bool online;
  late SosController controller;

  setUp(() {
    calls = [];
    now = DateTime(2026, 12, 3, 12);
    online = true;
    controller = SosController(
        serverUsable: () => false, // these pin the offline order: mesh first, then the server
      lastKnown: () async => (lat: 18.52, lon: 73.85, accuracyM: 900.0),
      gps: () async => (lat: 18.5205, lon: 73.8567, accuracyM: 8.0),
      battery: () async => 60,
      sendOnline: (at, kind, meshSid, groups) async {
        calls.add('online ${kind.name}');
        if (!online) throw Exception('offline');
        return (alertId: 5, liveSessionId: null);
      },
      updateOnline: (session, at, battery) async {},
      revokeOnline: (id) async => calls.add('revoke $id'),
      meshTrigger: (kind, lat, lon, b) async {
        calls.add('mesh ${kind.name}');
        return 'abcdef01';
      },
      meshUpdate: (lat, lon, b) async => true,
      meshCancel: () async {
        calls.add('cancel');
        return true;
      },
      meshState: () async => MeshInfo(hasIdentity: true, scanning: true, bluetoothOn: true, bleSupported: true, scanPermitted: true, advertisePermitted: true, advertising: true, advertiseFailed: false, serviceRunning: true, sessions: []),
      meshEvents: const Stream.empty(),
      now: () => now,
    );
  });

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    addTearDown(controller.dispose); // before the pending-timer check, unlike tearDown()
    await tester.pumpWidget(ProviderScope(child: MaterialApp(
      theme: buildTheme(Brightness.dark),
      home: SosScreen(controller: controller, haptics: _NoHaptics(), call: (n) async => calls.add('call $n')),
    )));
    await tester.pump();
  }

  Future<void> holdToSend(WidgetTester tester) async {
    final g = await tester.startGesture(tester.getCenter(find.byType(SosHoldButton)));
    await tester.pump(); // the hold's clock starts with the next frame
    await tester.pump(const Duration(milliseconds: 5100));
    await g.up();
    await tester.pump();
    await tester.pump();
  }

  testWidgets('pick what happened, hold, and the SOS goes out as that kind', (tester) async {
    await open(tester);
    await tester.tap(find.text('Medical emergency'));
    await tester.pump();
    await holdToSend(tester);
    expect(calls, ['mesh medical', 'online medical']);
    expect(find.text('SOS sent'), findsOneWidget);
    expect(find.text("I'm safe, cancel SOS"), findsOneWidget);
  });

  testWidgets("within 60 s, I'm safe cancels at once", (tester) async {
    await open(tester);
    await holdToSend(tester);
    await tester.tap(find.text("I'm safe, cancel SOS"));
    await tester.pump();
    await tester.pump();
    expect(find.byType(AlertDialog), findsNothing);
    expect(calls.sublist(calls.length - 2), ['cancel', 'revoke 5']);
    expect(find.byType(SosHoldButton), findsOneWidget);
  });

  testWidgets('after 60 s, cancelling asks first', (tester) async {
    await open(tester);
    await holdToSend(tester);
    now = now.add(const Duration(minutes: 2));
    await tester.tap(find.text("I'm safe, cancel SOS"));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.text('Keep SOS on'));
    await tester.pumpAndSettle();
    expect(calls, isNot(contains('cancel')));
    await tester.tap(find.text("I'm safe, cancel SOS"));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel SOS'));
    await tester.pumpAndSettle();
    expect(calls, contains('cancel'));
  });

  testWidgets('without internet it says the SOS is going over Bluetooth', (tester) async {
    online = false;
    await open(tester);
    await holdToSend(tester);
    expect(find.text('No internet. Phones nearby will pass your SOS on.'), findsOneWidget);
  });

  testWidgets('112 is one tap away, before and after sending', (tester) async {
    await open(tester);
    await tester.tap(find.text('Call 112'));
    await tester.pump();
    expect(calls, ['call 112']);
    await holdToSend(tester);
    await tester.pump(const Duration(milliseconds: 300)); // the idle view has faded out
    expect(find.text('Call 112'), findsOneWidget);
  });
}
