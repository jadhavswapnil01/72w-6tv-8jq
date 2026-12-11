import 'package:flutter/foundation.dart';

/// "Share location" asked from outside Home (the notification's button, `saarthi://share-location`):
/// Home opens its share choices when this ticks.
abstract final class ShareLocationRequest {
  static final ValueNotifier<int> asks = ValueNotifier<int>(0);

  static DateTime? _last;

  /// One ask per link: the same link can reach the app twice (the link service and the system).
  static void ask() {
    final now = DateTime.now();
    if (_last != null && now.difference(_last!) < const Duration(seconds: 3)) return;
    _last = now;
    asks.value++;
  }
}
