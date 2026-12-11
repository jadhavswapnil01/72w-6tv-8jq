import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import '../storage/prefs_string_store.dart';
import 'fcm_token_sync.dart';

/// The calls Firebase offers for this install's push address.
abstract interface class PushPort {
  Future<void> register();
  Future<void> unregister();

  /// Each Firebase Installation ID (FID) Firebase registers for direct sends.
  Stream<String> get onRegistered;
}

/// Firebase's side of [PushPort].
///
/// Unregistering also turns auto-init off: while it is on, Firebase re-registers the install at
/// the next start, reviving an address the backend may still hold for the user who signed out
/// (when that sign-out could not reach the backend). Registering turns it back on.
class FirebasePushPort implements PushPort {
  FirebasePushPort({FirebaseMessaging Function()? messaging})
      : _instance = messaging ?? (() => FirebaseMessaging.instance);

  final FirebaseMessaging Function() _instance;
  FirebaseMessaging get _messaging => _instance();

  @override
  Future<void> register() async {
    await _messaging.setAutoInitEnabled(true);
    await _messaging.register();
  }

  @override
  Future<void> unregister() async {
    try {
      await _messaging.unregister();
    } finally {
      await _messaging.setAutoInitEnabled(false);
    }
  }

  @override
  Stream<String> get onRegistered => _messaging.onRegistered;
}

/// This device's push address: its Firebase Installation ID, which the backend sends to.
///
/// Firebase delivers the ID through `onRegistered`, possibly before anyone asks for it (during
/// sign-in, say), so this watches from first use and keeps the latest one on the device.
class PushAddress {
  PushAddress(this._port, this._store,
      {this._firstWait = const Duration(seconds: 5), this._callLimit = const Duration(seconds: 10)});

  static final PushAddress instance = PushAddress(FirebasePushPort(), PrefsStringStore());

  @visibleForTesting
  static const storeKey = 'push.address';

  final PushPort _port;
  final StringStore _store;
  final Duration _firstWait;
  final Duration _callLimit;
  final _changes = StreamController<String>.broadcast();
  StreamSubscription<String>? _watch;
  Future<void> _lastCall = Future<void>.value();
  int _calls = 0;

  /// Firebase calls run one at a time, in the order asked, so the last request wins: a
  /// sign-out's unregister lands after a register still running from start-up. A call starts
  /// at once when none is running; one that hangs holds the next back for [_callLimit] at most.
  Future<void> _inOrder(Future<void> Function() call) {
    final run = _calls == 0 ? Future.sync(call) : _lastCall.then((_) => call());
    _calls++;
    _lastCall = run
        .timeout(_callLimit, onTimeout: () {})
        .catchError((Object _) {})
        .whenComplete(() => _calls--);
    return run;
  }

  void _watchRegistrations() {
    _watch ??= _port.onRegistered.listen((fid) async {
      await _store.write(storeKey, fid);
      _changes.add(fid);
    });
  }

  /// Registers this install and returns its address.
  ///
  /// A stored address comes back at once: registering needs the network, and an address
  /// Firebase issues later reaches [changes]. With none stored yet, this waits up to
  /// [_firstWait] for Firebase's first one and gives null if it has not come; a failed
  /// registration is thrown.
  Future<String?> current() async {
    _watchRegistrations();
    final known = await stored();
    if (known != null) {
      unawaited(_inOrder(_port.register).catchError((Object e) => debugPrint('[push] register failed: $e')));
      return known;
    }
    final next = _nextAddress(); // listen before register(): Firebase may answer at once
    return Future.any([next, _inOrder(_port.register).then((_) => next)]);
  }

  /// The next address within [_firstWait], else null. Stops listening either way.
  Future<String?> _nextAddress() {
    final result = Completer<String?>();
    late final StreamSubscription<String> sub;
    final timer = Timer(_firstWait, () {
      sub.cancel();
      if (!result.isCompleted) result.complete(null);
    });
    sub = _changes.stream.listen((fid) {
      timer.cancel();
      sub.cancel();
      if (!result.isCompleted) result.complete(fid);
    });
    return result.future;
  }

  /// The address last stored on this device, without registering; null when there is none.
  Future<String?> stored() async {
    final value = await _store.read(storeKey);
    return value == null || value.isEmpty ? null : value;
  }

  /// Every address Firebase registers while the app runs, after it is stored.
  Stream<String> get changes {
    _watchRegistrations();
    return _changes.stream;
  }

  /// Sign-out: pushes to this install stop, and the stored address is forgotten.
  Future<void> revoke() async {
    await _inOrder(_port.unregister);
    await _store.write(storeKey, '');
  }
}
