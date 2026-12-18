// lib/core/session/session_guard.dart
//
// Decides whether the signed-in session is still good, and signs the user out ONLY when the
// Saarthi server itself says it is not. Being offline, on a slow or dead connection, on a
// captive Wi-Fi, or the server being down or restarting never signs anyone out: the app keeps
// working offline with what it has.
//
// It checks:
//   * when any request that carried our token comes back 401 (the shared HTTP client tells it);
//   * when the app comes back to the foreground after a while;
//   * when the network comes back after an outage (the server may have been wiped meanwhile);
//   * at start-up (bootstrap's 'session' step).
//
// A check is one GET /auth/me. Only these answers sign out:
//   * 401 (token rejected, expired, or the account no longer exists);
//   * 404 "User not found" from servers older than the 401 fix.
// Anything else (no answer, timeout, 5xx, a tunnel error page) changes nothing.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../app/auth_state.dart';
import '../../services/api_service.dart';
import '../../services/database_service.dart';
import '../net/connectivity_service.dart';

enum SessionVerdict { valid, rejected, unknown }

/// What the server said about the session, from one /auth/me answer.
@visibleForTesting
SessionVerdict verdictFor(int status, {String body = '', Map<String, String> headers = const {}}) {
  if (headers.containsKey('ngrok-error-code')) return SessionVerdict.unknown;
  if (status >= 200 && status < 300) return SessionVerdict.valid;
  if (status == 401) return SessionVerdict.rejected;
  if (status == 404) {
    // Older servers answered a deleted account with 404 "User not found". A 404 for any other
    // reason (a proxy without the route) is not proof of anything.
    try {
      final detail = (json.decode(body) as Map<String, dynamic>)['detail'];
      if (detail is String && detail.toLowerCase().contains('user not found')) return SessionVerdict.rejected;
    } catch (_) {}
  }
  return SessionVerdict.unknown;
}

class SessionGuard {
  SessionGuard._();
  static final SessionGuard instance = SessionGuard._();

  Future<void>? _running;
  DateTime? _lastCheck;
  StreamSubscription<void>? _restored;

  /// Checks again whenever the network comes back. Safe to call many times.
  void start() {
    _restored ??= ConnectivityService.instance.restored.listen(
      (_) => unawaited(check(minGap: const Duration(seconds: 20))),
    );
  }

  /// A request with our token came back 401. [gone]: the server said the account no longer exists.
  void onUnauthorized({required bool gone}) {
    if (!AuthState.instance.isSignedIn) return; // e.g. a wrong code while signing in
    if (gone) {
      unawaited(_signOut(gone: true));
      return;
    }
    unawaited(check());
  }

  /// The app came back to the foreground.
  void onResume() => unawaited(check(minGap: const Duration(minutes: 2)));

  /// One check at a time; skipped while offline, and when one ran within [minGap].
  Future<void> check({Duration minGap = Duration.zero}) {
    if (!AuthState.instance.isSignedIn) return Future.value();
    final last = _lastCheck;
    if (minGap > Duration.zero && last != null && DateTime.now().difference(last) < minGap) return Future.value();
    return _running ??= _check().whenComplete(() => _running = null);
  }

  Future<void> _check() async {
    final net = ConnectivityService.instance.current;
    if (net.offline || net.backend == Reach.no) return; // offline features take over; nothing to decide
    final token = await DatabaseService().getValidAuthToken();
    if (token == null) return; // locally expired: the API client's refresh deals with it
    _lastCheck = DateTime.now();
    http.Response res;
    try {
      res = await http
          .get(
            Uri.parse('${ApiService().baseUrl}/auth/me'),
            headers: {
              'Authorization': 'Bearer $token',
              'Accept': 'application/json',
              'ngrok-skip-browser-warning': 'true',
            },
          )
          .timeout(const Duration(seconds: 15));
    } catch (e) {
      debugPrint('[session] check skipped: no answer ($e)');
      return;
    }
    final verdict = verdictFor(res.statusCode, body: res.body, headers: res.headers);
    if (verdict != SessionVerdict.rejected) return;
    await _signOut(gone: res.headers['x-saarthi-session'] == 'gone' || res.statusCode == 404);
  }

  Future<void> _signOut({required bool gone}) async {
    if (!AuthState.instance.isSignedIn) return;
    AuthState.instance.signOutNote = gone ? SignOutNote.accountGone : SignOutNote.expired;
    await AuthState.instance.sessionExpired();
  }
}
