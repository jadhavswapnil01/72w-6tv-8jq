// lib/core/security/app_identity.dart
//
// Package name + signing-certificate SHA-1 of the running APK, sent as
// X-Android-Package / X-Android-Cert so a Places API key restricted to "Android apps"
// accepts REST calls from this app (and rejects the same key used from anywhere else).
// This is a restriction, not authentication: it stops casual reuse of a key lifted from
// the APK. Keep quotas and budget alerts on as the real backstop.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

abstract final class AppIdentity {
  static const _channel = MethodChannel('saarthi/app_identity');
  static Future<Map<String, String>>? _cached;

  /// Empty off Android or when the platform cannot answer (calls then fail with 403, visibly).
  static Future<Map<String, String>> headers() => _cached ??= _load();

  static Future<Map<String, String>> _load() async {
    if (!Platform.isAndroid) return const {};
    try {
      final info = await _channel.invokeMapMethod<String, String>('get');
      final pkg = info?['package'];
      final cert = info?['sha1'];
      if (pkg == null || pkg.isEmpty || cert == null || cert.isEmpty) return const {};
      return {'X-Android-Package': pkg, 'X-Android-Cert': cert};
    } on PlatformException catch (e) {
      debugPrint('[identity] unavailable: ${e.code}');
      return const {};
    } on MissingPluginException {
      return const {};
    }
  }
}
