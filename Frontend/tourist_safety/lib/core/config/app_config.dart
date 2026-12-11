// lib/core/config/app_config.dart
//
// Build-time configuration. Nothing here is committed: values come from
//   flutter run   --dart-define-from-file=secrets.json
//   flutter build apk --release --dart-define-from-file=secrets.json
// (secrets.json is gitignored; see secrets.example.json).
//
// Replaces flutter_dotenv: the `.env` file is no longer bundled as an asset, so it can
// no longer be read out of the APK.
import 'package:flutter/foundation.dart';

abstract final class AppConfig {
  static const apiBaseUrl = String.fromEnvironment('API_BASE_URL');
  static const placesApiKey = String.fromEnvironment('PLACES_API_KEY');

  /// Debug builds only: pre-filled phone number, from DEV_PHONE or DEMO_PHONE define.
  static const String _devPhoneDefine = String.fromEnvironment('DEV_PHONE');
  static const String _demoPhoneDefine = String.fromEnvironment('DEMO_PHONE');
  static String get devPhone => kReleaseMode ? '' : (_devPhoneDefine.isNotEmpty ? _devPhoneDefine : _demoPhoneDefine);
  static String get demoPhone => devPhone;

  static const String privacyPolicyUrl = String.fromEnvironment('PRIVACY_POLICY_URL');
  static const String accountDeletionUrl = String.fromEnvironment('DELETION_URL');
  static const String grievanceEmail = String.fromEnvironment('GRIEVANCE_EMAIL');

  static const int otpLength = 6;
  /// The server refuses a new code within 60 s of the last one (spec §5.16).
  static const int otpResendSeconds = 60;

  /// The API root, without a trailing slash. Fails loudly instead of silently talking to
  /// a hard-coded tunnel. Release builds must use https.
  static String get apiBase {
    final url = apiBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (url.isEmpty) {
      throw StateError('API_BASE_URL is not set. Build with --dart-define-from-file=secrets.json.');
    }
    if (kReleaseMode && !url.startsWith('https://')) {
      throw StateError('Release builds must use an https API_BASE_URL.');
    }
    return url;
  }

  /// Call once, early in main(): problems that would otherwise show up as odd runtime errors.
  static List<String> validate() => [
        if (apiBaseUrl.trim().isEmpty) 'API_BASE_URL is missing',
        if (placesApiKey.trim().isEmpty) 'PLACES_API_KEY is missing (place search and photos will fail)',
      ];
}
