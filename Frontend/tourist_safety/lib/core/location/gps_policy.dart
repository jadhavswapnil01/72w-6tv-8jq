// lib/core/location/gps_policy.dart
import 'package:geolocator/geolocator.dart';

/// The one place that decides how accurate a location request may be.
/// Plan rule: GPS (high accuracy) only while a map is visible and during the user's own SOS.
///
/// geolocator on Android turns accuracy into Fused-provider priorities:
///   medium        -> PRIORITY_BALANCED_POWER_ACCURACY (Wi-Fi and cell, GPS chip stays off)
///   high/best/... -> PRIORITY_HIGH_ACCURACY            (GPS)
/// so "best" is no better than "high" on Android; only the stream interval and filter matter.
abstract final class GpsPolicy {
  /// Map tab on screen: ~10 m / 5 s steps move the blue dot smoothly without burning battery.
  static LocationSettings mapStream() => AndroidSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 10,
        intervalDuration: const Duration(seconds: 5),
      );

  /// The user's own SOS is active: faster, because rescuers follow this.
  static LocationSettings sosStream() => AndroidSettings(
        accuracy: LocationAccuracy.best,
        distanceFilter: 5,
        intervalDuration: const Duration(seconds: 3),
      );

  /// Everything else (sharing a location, a one-off lookup): one balanced fix, no GPS.
  static LocationSettings oneShot() => AndroidSettings(
        accuracy: LocationAccuracy.medium,
        timeLimit: const Duration(seconds: 15),
      );

  /// A recent last-known fix when there is one, else a single balanced fix. Null when there is no permission or no fix.
  static Future<Position?> lastOrBalanced({Duration maxAge = const Duration(minutes: 10)}) async {
    Position? last;
    try {
      last = await Geolocator.getLastKnownPosition();
      if (last != null && DateTime.now().difference(last.timestamp) < maxAge) return last;
      final permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) return last;
      return await Geolocator.getCurrentPosition(locationSettings: oneShot());
    } catch (_) {
      return last;
    }
  }
}
