import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:tourist_safety/app/theme/app_theme.dart';
import 'package:tourist_safety/features/map/way_on_map.dart';
import 'package:tourist_safety/features/mesh/mesh_source.dart';
import 'package:tourist_safety/features/mesh/mesh_status_screen.dart';
import 'package:tourist_safety/features/sos/mesh_sos_detail_screen.dart';

MeshSos sos(
  String sid, {
  bool own = false,
  MeshSessionState state = MeshSessionState.active,
  String? name,
  int? rssi = -60,
  double? lat,
  double? lon,
  int? kind,
  bool relaying = true,
  int hop = 1,
}) =>
    MeshSos(
      sid: sid,
      own: own,
      state: state,
      hop: hop,
      rssi: rssi,
      name: name,
      lat: lat,
      lon: lon,
      kind: kind,
      batteryPct: 60,
      sentAtMs: DateTime(2026, 12, 3, 11, 50).millisecondsSinceEpoch,
      lastHeardMs: DateTime(2026, 12, 3, 11, 58).millisecondsSinceEpoch,
      relaying: relaying,
    );

class FakeMesh {
  MeshInfo info = MeshInfo(hasIdentity: true, scanning: true, bluetoothOn: true, bleSupported: true, scanPermitted: true, advertisePermitted: true, advertising: true, advertiseFailed: false, serviceRunning: true, sessions: []);
  GuardianStatus status = GuardianStatus(enabled: true, running: true, scannerEnabled: true, scannerActive: true);
  final updates = StreamController<MeshInfo>.broadcast();
  final calls = <String>[];
  bool bluetooth = true;

  MeshSource source() => MeshSource(
        bluetoothOn: () async => bluetooth,
        turnOnBluetooth: () async {
          calls.add('bluetooth on');
          bluetooth = true;
          info = MeshInfo(hasIdentity: true, scanning: true, bluetoothOn: true, bleSupported: true, scanPermitted: true, advertisePermitted: true, advertising: true, advertiseFailed: false, serviceRunning: true, sessions: []);
        },
        load: () async => info,
        updates: updates.stream,
        here: () async => (lat: 18.5204, lon: 73.8600),
        status: () async => status,
        setVisible: (v) async => calls.add('visible $v'),
        setScanner: (on) async => calls.add('scanner $on'),
        stopRelaying: (sid) async => calls.add('stop $sid'),
        now: () => DateTime(2026, 12, 3, 12),
      );
}

Future<void> show(WidgetTester tester, Widget screen) async {
  // A fresh state each time (the same screen type at the same place would otherwise keep its state).
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(theme: buildTheme(Brightness.dark), home: KeyedSubtree(key: UniqueKey(), child: screen)),
    ),
  );
  await tester.pump();
  await tester.pump();
}

void main() {
  group('mesh status', () {
    testWidgets('lists who nearby asked for help, members by name', (tester) async {
      final m = FakeMesh()
        ..info = MeshInfo(hasIdentity: true, scanning: true, bluetoothOn: true, bleSupported: true, scanPermitted: true, advertisePermitted: true, advertising: true, advertiseFailed: false, serviceRunning: true, sessions: [
          sos('00000001', name: 'Asha', kind: 1, lat: 18.5204, lon: 73.8567),
          sos('00000002', rssi: -80),
        ]);
      final opened = <String>[];
      await show(tester, MeshStatusScreen(source: m.source(), onOpen: opened.add));
      expect(find.text('Listening for SOS nearby'), findsOneWidget);
      expect(find.text('Asha needs help'), findsOneWidget);
      expect(find.text('Medical emergency · 350 m away'), findsOneWidget);
      expect(find.text('Someone nearby needs help'), findsOneWidget);
      expect(find.text('Emergency · Within about 30 m'), findsOneWidget);
      await tester.tap(find.text('Asha needs help'));
      expect(opened, ['00000001']);
    });

    testWidgets('scans at full speed only while open', (tester) async {
      final m = FakeMesh();
      await show(tester, MeshStatusScreen(source: m.source(), onOpen: (_) {}));
      expect(m.calls, ['visible true']);
      expect(find.text('No one nearby has asked for help.'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      expect(m.calls, ['visible true', 'visible false']);
    });

    testWidgets('new SOS appear as they are heard', (tester) async {
      final m = FakeMesh();
      await show(tester, MeshStatusScreen(source: m.source(), onOpen: (_) {}));
      m.updates.add(MeshInfo(hasIdentity: true, scanning: true, bluetoothOn: true, bleSupported: true, scanPermitted: true, advertisePermitted: true, advertising: true, advertiseFailed: false, serviceRunning: true, sessions: [sos('00000003')]));
      await tester.pump(); // delivers the event, which schedules a frame
      await tester.pump();
      expect(find.text('Someone nearby needs help'), findsOneWidget);
    });

    testWidgets('a paused scanner can be resumed here', (tester) async {
      final m = FakeMesh()
        ..info = MeshInfo(hasIdentity: true, scanning: false, bluetoothOn: true, bleSupported: true, scanPermitted: true, advertisePermitted: true, advertising: true, advertiseFailed: false, serviceRunning: true, sessions: [])
        ..status = GuardianStatus(enabled: true, running: true, scannerEnabled: false, scannerActive: false);
      await show(tester, MeshStatusScreen(source: m.source(), onOpen: (_) {}));
      expect(find.text('SOS scanner paused'), findsOneWidget);
      m.status = GuardianStatus(enabled: true, running: true, scannerEnabled: true, scannerActive: true);
      m.info = MeshInfo(hasIdentity: true, scanning: true, bluetoothOn: true, bleSupported: true, scanPermitted: true, advertisePermitted: true, advertising: true, advertiseFailed: false, serviceRunning: true, sessions: []);
      await tester.tap(find.text('Resume'));
      await tester.pump();
      await tester.pump();
      expect(m.calls, contains('scanner true'));
      expect(find.text('Listening for SOS nearby'), findsOneWidget);
    });

    testWidgets('says what is missing when it cannot listen', (tester) async {
      final m = FakeMesh()..info = MeshInfo(hasIdentity: false, scanning: false, bluetoothOn: true, bleSupported: true, scanPermitted: true, advertisePermitted: true, advertising: true, advertiseFailed: false, serviceRunning: true, sessions: []);
      await show(tester, MeshStatusScreen(source: m.source(), onOpen: (_) {}));
      expect(find.text('Not set up yet'), findsOneWidget);

      final off = FakeMesh()
        ..info = MeshInfo(hasIdentity: true, scanning: false, bluetoothOn: true, bleSupported: true, scanPermitted: true, advertisePermitted: true, advertising: true, advertiseFailed: false, serviceRunning: true, sessions: [])
        ..status = GuardianStatus(enabled: true, running: true, scannerEnabled: true, scannerActive: false);
      await show(tester, MeshStatusScreen(source: off.source(), onOpen: (_) {}));
      expect(find.text('Not listening'), findsOneWidget);
      expect(find.text('Turn on Bluetooth and allow Nearby devices for Saarthi.'), findsOneWidget);
    });
  });

  group('mesh status, Bluetooth off', () {
    testWidgets('says SOS relay needs it, and turns it on from here', (tester) async {
      final m = FakeMesh()
        ..bluetooth = false
        ..info = MeshInfo(hasIdentity: true, scanning: false, bluetoothOn: true, bleSupported: true, scanPermitted: true, advertisePermitted: true, advertising: true, advertiseFailed: false, serviceRunning: true, sessions: []);
      await show(tester, MeshStatusScreen(source: m.source(), onOpen: (_) {}));
      expect(find.text('Bluetooth is off'), findsOneWidget);
      expect(find.textContaining('pass on an SOS'), findsOneWidget);
      await tester.tap(find.text('Turn on'));
      await tester.pump();
      expect(m.calls, contains('bluetooth on'));
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(find.text('Listening for SOS nearby'), findsOneWidget);
      await tester.pumpWidget(const SizedBox()); // no re-check left running
      await tester.pump(const Duration(seconds: 5));
    });
  });

  group('mesh SOS detail', () {
    testWidgets('a group member: who, what, where, and a way to get there', (tester) async {
      final m = FakeMesh()
        ..info = MeshInfo(hasIdentity: true, scanning: true, bluetoothOn: true, bleSupported: true, scanPermitted: true, advertisePermitted: true, advertising: true, advertiseFailed: false, serviceRunning: true, sessions: [
          sos('0a1b2c3d', name: 'Asha', kind: 2, lat: 18.5204, lon: 73.8567, hop: 2),
        ]);
      final launched = <Uri>[];
      await show(tester, MeshSosDetailScreen(sid: '0a1b2c3d', source: m.source(), launch: (u) async => launched.add(u)));
      expect(find.text('Asha needs help'), findsOneWidget);
      expect(find.text('Accident'), findsOneWidget);
      expect(find.text('350 m away'), findsOneWidget);
      expect(find.text('Passed on by 2 phones'), findsOneWidget);
      expect(find.text('Battery about 60%'), findsOneWidget);
      await tester.tap(find.text('Directions'));
      // Our own map first; Google Maps is one tap further there.
      final way = WayOnMap.asked.value?.spot;
      expect((way?.at.latitude, way?.at.longitude, way?.person), (18.5204, 73.8567, true));
      WayOnMap.asked.value = null;
      expect(launched, isEmpty);
      await tester.tap(find.text('Call 112'));
      expect(launched.last.toString(), 'tel:112');
    });

    testWidgets('a stranger stays anonymous and has no location', (tester) async {
      final m = FakeMesh()..info = MeshInfo(hasIdentity: true, scanning: true, bluetoothOn: true, bleSupported: true, scanPermitted: true, advertisePermitted: true, advertising: true, advertiseFailed: false, serviceRunning: true, sessions: [sos('0a1b2c3d', hop: 0)]);
      await show(tester, MeshSosDetailScreen(sid: '0a1b2c3d', source: m.source(), launch: (_) async {}));
      expect(find.text('Someone nearby needs help'), findsOneWidget);
      expect(find.text('Within about 10 m'), findsOneWidget);
      expect(find.text('Heard directly'), findsOneWidget);
      expect(find.text('Directions'), findsNothing);
    });

    testWidgets('a cancelled SOS can stop being relayed', (tester) async {
      final m = FakeMesh()
        ..info = MeshInfo(hasIdentity: true, scanning: true, bluetoothOn: true, bleSupported: true, scanPermitted: true, advertisePermitted: true, advertising: true, advertiseFailed: false, serviceRunning: true, sessions: [
          sos('0a1b2c3d', state: MeshSessionState.cancelled),
        ]);
      await show(tester, MeshSosDetailScreen(sid: '0a1b2c3d', source: m.source(), launch: (_) async {}));
      expect(find.text('Help no longer needed'), findsOneWidget);
      await tester.tap(find.text('Stop relaying'));
      await tester.pump();
      expect(m.calls, contains('stop 0a1b2c3d'));
    });

    testWidgets('an SOS that is gone says so', (tester) async {
      final m = FakeMesh();
      await show(tester, MeshSosDetailScreen(sid: 'ffffffff', source: m.source(), launch: (_) async {}));
      expect(find.text('This SOS is no longer nearby.'), findsOneWidget);
    });
  });
}
