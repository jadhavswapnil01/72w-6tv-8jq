import 'dart:async';

import 'package:flutter/foundation.dart';

/// Minimal persistent string store (SharedPreferences in the app, a map in tests).
abstract interface class StringStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

/// Keeps the backend's copy of this device's FCM token current (`PUT /auth/fcm-token`):
/// uploads the token once per (user, token) and every refreshed token while running.
class FcmTokenSync {
  FcmTokenSync({
    required Future<String?> Function() getToken,
    required Stream<String> tokenRefresh,
    required Future<void> Function(String token) upload,
    required StringStore store,
  })  : _getToken = getToken,
        _tokenRefresh = tokenRefresh,
        _upload = upload,
        _store = store;

  static const _key = 'fcm.uploaded';

  final Future<String?> Function() _getToken;
  final Stream<String> _tokenRefresh;
  final Future<void> Function(String token) _upload;
  final StringStore _store;
  StreamSubscription<String>? _sub;
  String? _userId;

  Future<void> start(String userId) async {
    _userId = userId;
    _sub ??= _tokenRefresh.listen((token) => _sync(token));
    String? token;
    try {
      token = await _getToken();
    } catch (e) {
      debugPrint('[FCM] token unavailable: $e');
    }
    if (token != null) await _sync(token);
  }

  Future<void> _sync(String token) async {
    final user = _userId;
    if (user == null) return;
    final marker = '$user|$token';
    if (await _store.read(_key) == marker) return;
    try {
      await _upload(token);
      await _store.write(_key, marker);
    } catch (e) {
      debugPrint('[FCM] token upload failed, will retry on next start: $e');
    }
  }

  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    _userId = null;
  }

  /// Sign-out: stop listening AND forget what was uploaded, so the next sign-in uploads again.
  Future<void> forget() async {
    await stop();
    try {
      await _store.write(_key, '');
    } catch (e) {
      debugPrint('[FCM] marker not cleared: $e');
    }
  }
}
