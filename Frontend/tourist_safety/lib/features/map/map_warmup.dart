import 'dart:async';
import 'dart:io';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:google_maps_flutter_android/google_maps_flutter_android.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The first map of a run holds the whole app up, for up to a second, while Google's code is loaded. Done once and
/// ahead, at a moment when nothing moves, the map tab opens at once.
abstract final class MapWarmup {
  static const _kUsed = 'map_last_used';
  static Future<void>? _done;

  static Future<void> now() => _done ??= _warm();

  static Future<void> _warm() async {
    if (!Platform.isAndroid) return;
    try {
      await GoogleMapsFlutterAndroid().warmup();
    } catch (e) {
      debugPrint('[map] warm-up: $e');
    }
  }

  /// The map is on screen: next time it is made ready ahead.
  static Future<void> used() async {
    _done ??= Future.value();
    try {
      await (await SharedPreferences.getInstance()).setInt(_kUsed, DateTime.now().millisecondsSinceEpoch);
    } catch (_) {}
  }

  /// As soon as the app stands still, for those who used the map lately. Who never opens it does not pay for it.
  static Future<void> whenQuiet() async {
    final used = (await SharedPreferences.getInstance()).getInt(_kUsed);
    if (used == null) return;
    if (DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(used)) > const Duration(days: 14)) return;
    final frames = SchedulerBinding.instance;
    for (var tries = 0; tries < 90 && _done == null; tries++) {
      await Future<void>.delayed(const Duration(seconds: 1));
      final still = frames.transientCallbackCount == 0 && !frames.hasScheduledFrame;
      if (still && frames.lifecycleState == AppLifecycleState.resumed) return now();
    }
  }
}
