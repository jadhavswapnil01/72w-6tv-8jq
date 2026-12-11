// lib/core/storage/secure_token_store.dart
//
// The session token lives in flutter_secure_storage (Android Keystore-backed ciphers),
// not in the plain SQLite `auth_tokens` table. DatabaseService delegates to this.
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class AuthTokenRecord {
  const AuthTokenRecord({
    required this.tokenId,
    required this.accessToken,
    required this.tokenType,
    required this.createdAt,
    required this.expiresAt,
  });

  factory AuthTokenRecord.fromJson(Map<String, dynamic> j) => AuthTokenRecord(
        tokenId: j['token_id'] as String,
        accessToken: j['access_token'] as String,
        tokenType: (j['token_type'] as String?) ?? 'bearer',
        createdAt: DateTime.parse(j['created_at'] as String),
        expiresAt: DateTime.parse(j['expires_at'] as String),
      );

  /// The user id (the backend's token_id is the tourist id).
  final String tokenId;
  final String accessToken;
  final String tokenType;
  final DateTime createdAt;
  final DateTime expiresAt;

  Duration get lifetime => expiresAt.difference(createdAt);
  bool isExpiredAt(DateTime now) => !now.isBefore(expiresAt);

  Map<String, dynamic> toJson() => {
        'token_id': tokenId,
        'access_token': accessToken,
        'token_type': tokenType,
        'created_at': createdAt.toIso8601String(),
        'expires_at': expiresAt.toIso8601String(),
      };
}

class SecureTokenStore {
  SecureTokenStore._();
  static final SecureTokenStore instance = SecureTokenStore._();

  static const _key = 'auth.session.v1';
  static const _storage = FlutterSecureStorage();

  AuthTokenRecord? _memory;
  bool _loaded = false;

  /// Cached in memory: the Keystore is only asked once per process.
  Future<AuthTokenRecord?> read() async {
    if (_loaded) return _memory;
    try {
      final raw = await _storage.read(key: _key);
      _memory = raw == null ? null : AuthTokenRecord.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      _loaded = true;
    } catch (e) {
      // Unreadable (key lost, data restored from elsewhere): behave as signed out.
      debugPrint('[auth] stored session unreadable, signing out: $e');
      _memory = null;
      _loaded = true;
      try {
        await _storage.delete(key: _key);
      } catch (_) {}
    }
    return _memory;
  }

  Future<void> write(AuthTokenRecord record) async {
    await _storage.write(key: _key, value: jsonEncode(record.toJson()));
    _memory = record;
    _loaded = true;
  }

  Future<void> clear() async {
    _memory = null;
    try {
      await _storage.delete(key: _key);
      _loaded = true;
    } catch (e) {
      _loaded = false; // do not trust the cache if the delete may not have happened
      debugPrint('[auth] could not delete stored session: $e');
      rethrow;
    }
  }
}
