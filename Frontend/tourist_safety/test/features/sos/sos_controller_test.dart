import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:tourist_safety/features/sos/sos_controller.dart';

/// Records what the controller asks of the outside world.
class World {
  SosFix? estimate = (lat: 18.52, lon: 73.85, accuracyM: 900.0);
  SosFix? gps = (lat: 18.5205, lon: 73.8567, accuracyM: 8.0);
  bool online = true;
  bool meshReady = true;
  final calls = <String>[];

  /// The mesh session id each online post carried, so the server links the two.
  final onlineSids = <String?>[];

  /// The groups each online post named.
  final onlineGroups = <Set<String>>[];
  final meshEvents = StreamController<MeshInfo>.broadcast();
  MeshInfo state = MeshInfo(hasIdentity: true, scanning: true, bluetoothOn: true, bleSupported: true, scanPermitted: true, advertisePermitted: true, advertising: true, advertiseFailed: false, serviceRunning: true, sessions: []);
  DateTime now = DateTime(2026, 12, 3, 12);
  ({int alertId, String? liveSessionId, DateTime sentAt})? serverActive;

  SosController controller() => SosController(
        serverUsable: () => false, // these pin the offline order: mesh first, then the server
        lastKnown: () async => estimate,
        gps: () async => gps,
        battery: () async => 55,
        sendOnline: (at, kind, meshSid, groups) async {
          calls.add('online ${at.lat} ${kind.name}');
          onlineSids.add(meshSid);
          onlineGroups.add(groups);
          if (!online) throw Exception('offline');
          return (alertId: 77, liveSessionId: 'live-1');
        },
        updateOnline: (session, at, battery) async => calls.add('live $session ${at.lat} $battery'),
        revokeOnline: (id) async => calls.add('revoke $id'),
        meshTrigger: (kind, lat, lon, battery) async {
          if (!meshReady) throw const MeshNotReadyException('not set up');
          calls.add('mesh $lat ${kind.name} $battery');
          return '0a1b2c3d';
        },
        meshUpdate: (lat, lon, battery) async {
          calls.add('update $lat');
          return true;
        },
        meshCancel: () async {
          calls.add('cancel');
          return true;
        },
        meshState: () async => state,
        activeOnline: () async => serverActive,
        meshEvents: meshEvents.stream,
        now: () => now,
      );
}

MeshSos _own(MeshSessionState state, {int sentAtMs = 0}) =>
    MeshSos(sid: '0a1b2c3d', own: true, state: state, hop: 0, sentAtMs: sentAtMs, lastHeardMs: sentAtMs, relaying: true);

void main() {
  test("an SOS from a group's page names that group every time it is sent to the server", () {
    fakeAsync((async) {
      final w = World()..online = false;
      final c = w.controller();
      c.trigger(SosKind.general, groups: {'grp-1'});
      async.flushMicrotasks();
      w.online = true;
      async.elapse(const Duration(minutes: 1)); // the server is reached on a later try
      expect(w.onlineGroups, isNotEmpty);
      expect(w.onlineGroups.every((g) => g.length == 1 && g.contains('grp-1')), isTrue);
      c.dispose();
    });
  });

  test('an SOS from the SOS tab names no group (auto-share decides)', () {
    fakeAsync((async) {
      final w = World();
      final c = w.controller();
      c.trigger(SosKind.general);
      async.flushMicrotasks();
      expect(w.onlineGroups, [<String>{}]);
      c.dispose();
    });
  });

  test('an SOS goes over Bluetooth at once from the last estimate, then the server, then a GPS fix', () {
    fakeAsync((async) {
      final w = World();
      final c = w.controller();
      c.trigger(SosKind.medical);
      async.flushMicrotasks();
      expect(w.calls, ['mesh 18.52 medical 55', 'online 18.52 medical', 'update 18.5205', 'live live-1 18.5205 55']);
      expect(c.value.phase, SosPhase.active);
      expect(c.value.online, isTrue);
      expect(c.value.mesh, isTrue);
      expect(c.value.note, isNull);
      expect(c.value.at!.accuracyM, 8.0);
      expect(w.onlineSids, ['0a1b2c3d'], reason: 'the server links its alert to the mesh session');
      c.dispose();
    });
  });

  test('while active the position goes out every 20 s, and stops after cancel', () {
    fakeAsync((async) {
      final w = World();
      final c = w.controller();
      c.trigger(SosKind.general);
      async.flushMicrotasks();
      w.calls.clear();
      w.gps = (lat: 18.53, lon: 73.86, accuracyM: 6.0);
      async.elapse(const Duration(seconds: 20));
      expect(w.calls, ['update 18.53', 'live live-1 18.53 55']);
      async.elapse(const Duration(seconds: 20));
      expect(w.calls, ['update 18.53', 'live live-1 18.53 55', 'update 18.53', 'live live-1 18.53 55']);
      c.cancel();
      async.flushMicrotasks();
      w.calls.clear();
      async.elapse(const Duration(minutes: 2));
      expect(w.calls, isEmpty);
      c.dispose();
    });
  });

  test('without internet the SOS still goes out over Bluetooth, and reaches the server when it can', () {
    fakeAsync((async) {
      final w = World()..online = false;
      final c = w.controller();
      c.trigger(SosKind.general);
      async.flushMicrotasks();
      expect(c.value.phase, SosPhase.active);
      expect(c.value.mesh, isTrue);
      expect(c.value.online, isFalse);
      expect(c.value.note, 'No internet. Phones nearby will pass your SOS on.');
      w.online = true;
      async.elapse(const Duration(seconds: 20));
      expect(c.value.online, isTrue);
      expect(c.value.note, isNull);
      c.dispose();
    });
  });

  test('without mesh keys the SOS goes to the server only', () {
    fakeAsync((async) {
      final w = World()..meshReady = false;
      final c = w.controller();
      c.trigger(SosKind.general);
      async.flushMicrotasks();
      expect(c.value.online, isTrue);
      expect(c.value.mesh, isFalse);
      expect(w.calls.where((s) => s.startsWith('update')), isEmpty);
      expect(w.onlineSids, [null]);
      c.dispose();
    });
  });

  test('no position at all: nothing is sent as 0,0; it goes out once a fix arrives', () {
    fakeAsync((async) {
      final w = World()
        ..estimate = null
        ..gps = null;
      final c = w.controller();
      c.trigger(SosKind.lost);
      async.flushMicrotasks();
      expect(w.calls, isEmpty);
      expect(c.value.phase, SosPhase.active);
      expect(c.value.note, 'Finding your location. Turn on location if it is off.');
      w.gps = (lat: 18.6, lon: 73.9, accuracyM: 20.0);
      async.elapse(const Duration(seconds: 20));
      expect(w.calls, ['mesh 18.6 lost 55', 'online 18.6 lost']);
      c.dispose();
    });
  });

  test('cancelling needs no confirmation for 60 s, then it does', () {
    fakeAsync((async) {
      final w = World();
      final c = w.controller();
      c.trigger(SosKind.general);
      async.flushMicrotasks();
      expect(c.needsConfirmation, isFalse);
      w.now = w.now.add(const Duration(seconds: 59));
      expect(c.needsConfirmation, isFalse);
      w.now = w.now.add(const Duration(seconds: 2));
      expect(c.needsConfirmation, isTrue);
      c.cancel();
      async.flushMicrotasks();
      expect(w.calls.sublist(w.calls.length - 2), ['cancel', 'revoke 77']);
      expect(c.value.phase, SosPhase.idle);
      c.dispose();
    });
  });

  test('a second trigger while active does not start another SOS', () {
    fakeAsync((async) {
      final w = World();
      final c = w.controller();
      c.trigger(SosKind.general);
      async.flushMicrotasks();
      c.trigger(SosKind.fire);
      async.flushMicrotasks();
      expect(w.calls.where((s) => s.startsWith('mesh ') || s.startsWith('online ')).length, 2);
      c.dispose();
    });
  });

  test('"I\'m safe" from the notification: the server alert is revoked and the screen goes idle', () {
    fakeAsync((async) {
      final w = World();
      final c = w.controller();
      c.trigger(SosKind.general);
      async.flushMicrotasks();
      w.meshEvents.add(MeshInfo(hasIdentity: true, scanning: true, bluetoothOn: true, bleSupported: true, scanPermitted: true, advertisePermitted: true, advertising: true, advertiseFailed: false, serviceRunning: true, sessions: [_own(MeshSessionState.cancelled)]));
      async.flushMicrotasks();
      expect(c.value.phase, SosPhase.idle);
      expect(w.calls.last, 'revoke 77');
      expect(w.calls, isNot(contains('cancel')), reason: 'the mesh cancel already happened natively');
      c.dispose();
    });
  });

  test('after the app restarts, a running SOS is picked up again', () {
    fakeAsync((async) {
      final w = World();
      final sent = w.now.subtract(const Duration(seconds: 30));
      w.state = MeshInfo(hasIdentity: true, scanning: true, bluetoothOn: true, bleSupported: true, scanPermitted: true, advertisePermitted: true, advertising: true, advertiseFailed: false, serviceRunning: true, sessions: [
        _own(MeshSessionState.acked, sentAtMs: sent.millisecondsSinceEpoch),
      ]);
      final c = w.controller();
      c.restore();
      async.flushMicrotasks();
      expect(c.value.phase, SosPhase.active);
      expect(c.value.mesh, isTrue);
      expect(c.value.sentAt, sent);
      expect(c.needsConfirmation, isFalse);
      w.calls.clear();
      async.elapse(const Duration(seconds: 20));
      // The server alert id is not known after a restart: posting again returns the active
      // alert (the server never makes a second one), so a later cancel can revoke it.
      expect(w.calls, ['update 18.5205', 'online 18.5205 general']);
      expect(w.onlineSids, ['0a1b2c3d'], reason: 'the restored mesh session is linked too');
      expect(c.value.online, isTrue);
      c.dispose();
    });
  });

  test('after a restart, an SOS only the server knows about is picked up too', () {
    fakeAsync((async) {
      final w = World();
      final sent = DateTime(2026, 12, 3, 11, 59, 30);
      w.serverActive = (alertId: 91, liveSessionId: 'live-9', sentAt: sent);
      final c = w.controller();
      c.restore();
      async.flushMicrotasks();
      expect(c.value.phase, SosPhase.active);
      expect(c.value.online, isTrue);
      expect(c.value.mesh, isFalse);
      expect(c.value.sentAt, sent);
      w.calls.clear();
      async.elapse(const Duration(seconds: 20));
      expect(w.calls, ['mesh 18.5205 general 55', 'live live-9 18.5205 55'],
          reason: 'the first fix also sends it over Bluetooth, and moves the live position');
      c.cancel();
      async.flushMicrotasks();
      expect(w.calls.sublist(2), ['cancel', 'revoke 91']);
      c.dispose();
    });
  });

  test('restore with nothing running stays idle', () {
    fakeAsync((async) {
      final w = World();
      final c = w.controller();
      c.restore();
      async.flushMicrotasks();
      expect(c.value.phase, SosPhase.idle);
      async.elapse(const Duration(seconds: 60));
      expect(w.calls, isEmpty);
      c.dispose();
    });
  });
}
