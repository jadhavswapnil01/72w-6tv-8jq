// lib/core/logging/release_logging.dart
import 'package:flutter/foundation.dart';

/// Call first thing in main(). Release builds drop debugPrint output so identifiers,
/// response fragments and token events never reach logcat. (Kotlin Log.v/d/i are stripped
/// by R8, see the proguard rules.)
void installReleaseLogging() {
  if (kReleaseMode) {
    debugPrint = (String? message, {int? wrapWidth}) {};
  }
}
