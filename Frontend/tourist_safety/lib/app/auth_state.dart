import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/session/session_manager.dart';
import '../services/database_service.dart';

enum AuthStatus { unknown, signedIn, signedOut }

/// Why the app signed the user out by itself, for one line on the Welcome screen.
enum SignOutNote { expired, accountGone }

/// Sign-in state that drives the router's redirects. Resolved from the locally stored
/// token (no network), so the first screen never waits on the server.
class AuthState extends ChangeNotifier {
  AuthState._([this._onSignedOut]);

  @visibleForTesting
  factory AuthState.forTesting() => AuthState._();

  /// The app's instance wipes the session whenever the user goes from signed in to signed out.
  static final AuthState instance = AuthState._(
    () => unawaited(SessionManager.instance.teardown()),
  );

  final void Function()? _onSignedOut;

  AuthStatus _status = AuthStatus.unknown;
  AuthStatus get status => _status;
  bool get isSignedIn => _status == AuthStatus.signedIn;

  /// Increments at every sign-out. Key the app's ProviderScope on it so no provider keeps
  /// the previous user's data alive.
  int _epoch = 0;
  int get epoch => _epoch;

  void _set(AuthStatus status) {
    if (status == _status) return;
    final was = _status;
    _status = status;
    if (was == AuthStatus.signedIn && status == AuthStatus.signedOut) {
      _epoch++;
      _onSignedOut?.call();
    }
    notifyListeners();
  }

  Future<AuthStatus> resolveLocally({
    Future<String?> Function()? readToken,
  }) async {
    if (readToken == null) await SessionManager.instance.recoverIfInterrupted();
    final read = readToken ?? DatabaseService().getValidAuthToken;
    String? token;
    try {
      token = await read();
    } catch (e) {
      debugPrint('[AuthState] token read failed: $e');
    }
    _set(token == null ? AuthStatus.signedOut : AuthStatus.signedIn);
    return _status;
  }

  /// Set just before an automatic sign-out; Welcome shows it once and clears it.
  SignOutNote? signOutNote;

  /// Call after login/registration has stored the token.
  void markSignedIn() {
    signOutNote = null;
    _set(AuthStatus.signedIn);
  }

  /// Call after logout has cleared local data.
  void markSignedOut() => _set(AuthStatus.signedOut);

  /// The server rejected the token (HTTP 401). No-op unless signed in, so a wrong OTP
  /// during login never bounces the user around.
  Future<void> sessionExpired({Future<void> Function()? clearTokens}) async {
    if (_status != AuthStatus.signedIn) return;
    signOutNote ??= SignOutNote.expired;
    try {
      await (clearTokens ?? DatabaseService().clearAuthTokens)();
    } catch (e) {
      debugPrint('[AuthState] clearing tokens failed: $e');
    }
    _set(AuthStatus.signedOut);
  }
}
