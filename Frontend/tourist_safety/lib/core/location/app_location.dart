// lib/core/location/app_location.dart
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:saarthi_core/saarthi_core.dart';

import 'location_capabilities.dart';
import 'location_service.dart' show LocationFix, LocationService;

/// What a feature needs from the position. Only [exact] may turn the GPS on.
enum LocationNeed {
  /// What the guardian already knows (cells, Wi-Fi, other apps' fixes). Free.
  ambient,

  /// A balanced network fix when the guardian's is too old. Wi-Fi/cell, no GPS.
  approximate,

  /// GPS. For live sharing, an own SOS, navigation, or when the user taps "Use GPS".
  exact,
}

enum PositionQuality { exact, good, approximate, coarse }

PositionQuality qualityFor(double? accuracyM) {
  if (accuracyM == null) return PositionQuality.coarse;
  if (accuracyM <= 50) return PositionQuality.exact;
  if (accuracyM <= 250) return PositionQuality.good;
  if (accuracyM <= 1500) return PositionQuality.approximate;
  return PositionQuality.coarse;
}

/// "about 40 m", "about 1.2 km".
String formatAccuracy(double? m) {
  if (m == null) return 'unknown accuracy';
  if (m < 1000) return '±${(m / 10).ceil() * 10} m';
  return '±${(m / 1000).toStringAsFixed(1)} km';
}

@immutable
class AppPosition {
  const AppPosition({required this.lat, required this.lon, required this.at, this.accuracyM, this.fromGuardian = false});

  final double lat;
  final double lon;
  final double? accuracyM;
  final DateTime at;
  final bool fromGuardian;

  PositionQuality get quality => qualityFor(accuracyM);
}

/// The one place the app asks where the user is, so each feature spends only the accuracy (and
/// battery) it needs, and only here is a location package called.
abstract final class AppLocation {
  static Future<AppPosition?> _guardian() async {
    try {
      final e = await SaarthiCore.getLastEstimate();
      if (e == null) return null;
      return AppPosition(
        lat: e.lat,
        lon: e.lon,
        accuracyM: e.accuracyM,
        at: DateTime.fromMillisecondsSinceEpoch(e.atMs),
        fromGuardian: true,
      );
    } catch (e) {
      debugPrint('[location] guardian estimate: $e');
      return null;
    }
  }

  static Future<AppPosition?> _platform(LocationAccuracy accuracy, Duration timeout) async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return null;
      final permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) return null;
      // geolocator uses the platform LocationManager by itself on phones without Play services.
      final p = await Geolocator.getCurrentPosition(locationSettings: AndroidSettings(accuracy: accuracy, timeLimit: timeout));
      return AppPosition(lat: p.latitude, lon: p.longitude, accuracyM: p.accuracy, at: p.timestamp);
    } catch (e) {
      debugPrint('[location] platform fix: $e');
      return null;
    }
  }

  /// The position at the cheapest level that satisfies [need]. Never prompts for permission.
  static Future<AppPosition?> current(LocationNeed need, {Duration? maxAge, Duration timeout = const Duration(seconds: 12)}) async {
    final age = maxAge ??
        switch (need) {
          LocationNeed.ambient => const Duration(minutes: 30),
          LocationNeed.approximate => const Duration(minutes: 5),
          LocationNeed.exact => const Duration(seconds: 30),
        };
    bool fresh(AppPosition? p) => p != null && DateTime.now().difference(p.at) <= age;

    switch (need) {
      case LocationNeed.ambient:
        final g = await _guardian();
        return fresh(g) ? g : null;
      case LocationNeed.approximate:
        final g = await _guardian();
        if (fresh(g) && (g!.accuracyM ?? double.infinity) <= 1500) return g;
        final p = await _platform(LocationAccuracy.medium, timeout);
        if (p == null) return g; // a stale guess beats nothing
        unawaited(LocationCaps.injectFix(lat: p.lat, lon: p.lon, accuracyM: p.accuracyM, at: p.at, refresh: false));
        return p;
      case LocationNeed.exact:
        return await exactOnce(refreshScore: false) ?? await current(LocationNeed.approximate);
    }
  }

  /// A stream of positions. [LocationNeed.exact] uses GPS, anything else a balanced provider.
  static Stream<AppPosition> track({
    LocationNeed need = LocationNeed.exact,
    Duration interval = const Duration(seconds: 10),
    int distanceM = 10,
  }) {
    final accuracy = need == LocationNeed.exact ? LocationAccuracy.high : LocationAccuracy.medium;
    return Geolocator.getPositionStream(
      locationSettings: AndroidSettings(accuracy: accuracy, distanceFilter: distanceM, intervalDuration: interval),
    ).map((p) => AppPosition(lat: p.latitude, lon: p.longitude, accuracyM: p.accuracy, at: p.timestamp));
  }

  /// True once the app has precise location. On Android 12+ a user may have allowed approximate only
  /// (permission_handler reports that as granted); asking for both permissions again shows the
  /// "switch to precise" dialog. Android remembers a refusal, so this never nags.
  static Future<bool> ensurePrecise() async {
    var caps = await LocationCaps.read();
    if (caps.fine) return true;
    await Permission.locationWhenInUse.request();
    caps = await LocationCaps.read();
    return caps.fine;
  }

  /// Where they are, sharp enough to say what is nearest: what the phone knows when it is at most [withinM] out by now,
  /// else the best reading of the next few seconds, else whatever is known. Never asks for permission.
  static Future<AppPosition?> here({double withinM = 60, Duration wait = const Duration(seconds: 7)}) async {
    final svc = LocationService.instance;
    await svc.init();
    LocationFix? known = svc.lastFix.value;
    if (await _guardian() case final g?) {
      known = LocationFix.best(LocationFix(lat: g.lat, lon: g.lon, accuracyM: g.accuracyM ?? 1500, at: g.at), known);
    }
    if (known == null || known.uncertaintyM() > withinM) {
      final found = await svc.precise(timeout: wait, goodM: 30, ask: false).timeout(wait + const Duration(seconds: 1), onTimeout: () => null);
      known = found == null ? known : LocationFix.best(found, known);
    }
    return known == null ? null : AppPosition(lat: known.lat, lon: known.lon, accuracyM: known.accuracyM, at: known.at);
  }

  /// The exact position the user asked for: the best GPS reading of the next seconds
  /// ([LocationService.precise]), kept by the guardian for every screen, with the score judged again.
  static Future<AppPosition?> exactOnce({bool refreshScore = true}) async {
    if (!await ensurePrecise()) return null;
    final p = await LocationService.instance.precise(refreshScore: refreshScore);
    return p == null ? null : AppPosition(lat: p.lat, lon: p.lon, accuracyM: p.accuracyM, at: p.at);
  }
}
