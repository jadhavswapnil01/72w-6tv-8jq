import 'dart:async';
import 'dart:io';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/core/push/fcm_token_sync.dart';
import 'package:tourist_safety/core/push/push_address.dart';

class _MapStore implements StringStore {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

class _FakePort implements PushPort {
  final registered = StreamController<String>.broadcast();
  int registers = 0;
  int unregisters = 0;

  /// What Firebase delivers after a register() call, if anything.
  String? deliverOnRegister;

  /// register() fails with this, if set.
  Object? registerError;

  /// register() completes only when this does, if set (a slow or absent network).
  Completer<void>? registerGate;

  @override
  Future<void> register() async {
    registers++;
    final error = registerError;
    if (error != null) throw error;
    final fid = deliverOnRegister;
    if (fid != null) scheduleMicrotask(() => registered.add(fid));
    await registerGate?.future;
  }

  @override
  Future<void> unregister() async => unregisters++;

  @override
  Stream<String> get onRegistered => registered.stream;
}

/// Records the calls FirebasePushPort makes on Firebase Messaging, in order.
class _FakeMessaging extends Fake implements FirebaseMessaging {
  final calls = <String>[];
  Object? unregisterError;

  @override
  Future<void> register({String? vapidKey, String? serviceWorkerScriptPath}) async => calls.add('register');

  @override
  Future<void> unregister() async {
    calls.add('unregister');
    final error = unregisterError;
    if (error != null) throw error;
  }

  @override
  Future<void> setAutoInitEnabled(bool enabled) async => calls.add('autoInit:$enabled');
}

void main() {
  late _FakePort port;
  late _MapStore store;
  late PushAddress address;

  setUp(() {
    port = _FakePort();
    store = _MapStore();
    address = PushAddress(port, store, firstWait: const Duration(milliseconds: 200));
  });

  test('current registers and returns the stored address', () async {
    await store.write(PushAddress.storeKey, 'fidA');
    expect(await address.current(), 'fidA');
    expect(port.registers, 1);
  });

  test('each new address is stored, and changes yields it', () async {
    final seen = <String>[];
    final sub = address.changes.listen(seen.add);
    port.registered.add('fidB');
    await pumpEventQueue();
    expect(seen, ['fidB']);
    expect(await store.read(PushAddress.storeKey), 'fidB');
    await sub.cancel();
  });

  test('an address Firebase delivers before anyone listens is still kept', () async {
    await address.current(); // starts watching; nothing stored yet
    port.registered.add('fidEarly');
    await pumpEventQueue();
    expect(await store.read(PushAddress.storeKey), 'fidEarly');
  });

  test('with nothing stored, current waits briefly for the first address', () async {
    port.deliverOnRegister = 'fidFirst';
    expect(await address.current(), 'fidFirst');
  });

  test('with nothing stored and nothing delivered, current gives null after the wait', () async {
    expect(await address.current(), isNull);
  });

  test('with an address stored, current does not wait on the network', () async {
    await store.write(PushAddress.storeKey, 'fidA');
    port.registerGate = Completer<void>(); // never completes
    expect(await address.current().timeout(const Duration(seconds: 1)), 'fidA');
    expect(port.registers, 1);
  });

  test('with an address stored, a failed register still returns it', () async {
    await store.write(PushAddress.storeKey, 'fidA');
    port.registerError = StateError('offline');
    expect(await address.current(), 'fidA');
    await pumpEventQueue(); // the failure is handled, not left uncaught
  });

  test('with nothing stored, a failed register reaches the caller', () async {
    port.registerError = StateError('no play services');
    await expectLater(address.current(), throwsStateError);
  });

  test('with nothing stored and register hanging, current gives null after the wait', () async {
    port.registerGate = Completer<void>(); // never completes
    expect(await address.current().timeout(const Duration(seconds: 1)), isNull);
  });

  test('stored reads the address without registering', () async {
    expect(await address.stored(), isNull);
    await store.write(PushAddress.storeKey, 'fidA');
    expect(await address.stored(), 'fidA');
    expect(port.registers, 0);
  });

  test('unregister waits for a register still in flight, so the sign-out sticks', () async {
    await store.write(PushAddress.storeKey, 'fidA');
    port.registerGate = Completer<void>();
    await address.current(); // its register() is still running
    final revoking = address.revoke();
    await pumpEventQueue();
    expect(port.unregisters, 0);
    port.registerGate!.complete();
    await revoking;
    expect(port.unregisters, 1);
  });

  test('a register that never finishes holds sign-out back only briefly', () async {
    address = PushAddress(port, store,
        firstWait: const Duration(milliseconds: 200), callLimit: const Duration(milliseconds: 200));
    await store.write(PushAddress.storeKey, 'fidA');
    port.registerGate = Completer<void>(); // never completes
    await address.current();
    await address.revoke().timeout(const Duration(seconds: 1));
    expect(port.unregisters, 1);
  });

  test('revoke unregisters and forgets', () async {
    await store.write(PushAddress.storeKey, 'fidA');
    await address.revoke();
    expect(port.unregisters, 1);
    expect(await address.stored(), isNull);
    expect(await address.current(), isNull);
  });

  group('FirebasePushPort', () {
    late _FakeMessaging messaging;
    late FirebasePushPort firebase;

    setUp(() {
      messaging = _FakeMessaging();
      firebase = FirebasePushPort(messaging: () => messaging);
    });

    test('register turns auto-init back on first', () async {
      await firebase.register();
      expect(messaging.calls, ['autoInit:true', 'register']);
    });

    // Firebase re-registers an unregistered install at the next start while auto-init is on,
    // reviving an address the backend may still hold for the user who signed out.
    test('unregister also turns auto-init off', () async {
      await firebase.unregister();
      expect(messaging.calls, ['unregister', 'autoInit:false']);
    });

    test('auto-init goes off even when unregister fails', () async {
      messaging.unregisterError = StateError('offline');
      await expectLater(firebase.unregister(), throwsStateError);
      expect(messaging.calls, ['unregister', 'autoInit:false']);
    });
  });

  test('the Android manifest enables installation-ID registration', () {
    // Without it, FirebaseMessaging.register() throws IllegalStateException on Android.
    final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    final tag = RegExp(r'<meta-data[^>]*firebase_messaging_installation_id_enabled[^>]*>').firstMatch(manifest);
    expect(tag, isNotNull, reason: 'meta-data firebase_messaging_installation_id_enabled is missing');
    expect(tag!.group(0), contains('android:value="true"'));
  });
}
