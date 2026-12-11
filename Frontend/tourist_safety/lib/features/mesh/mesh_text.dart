import 'dart:math' as math;

import 'package:saarthi_core/saarthi_core.dart';

/// Words for SOS heard over the mesh, matching the native alerts (MeshText.kt): strangers stay
/// anonymous with a rough distance from signal strength; group members are named, with what
/// happened and how far away they are.
abstract final class MeshText {
  static bool _over(MeshSos s) => s.state == MeshSessionState.cancelled || s.state == MeshSessionState.cancelAcked;

  static String headline(MeshSos s) {
    if (s.own) return _over(s) ? 'Your SOS, cancelled' : 'Your SOS';
    final name = s.name;
    if (_over(s)) return name == null ? 'Help no longer needed' : '$name is safe';
    return name == null ? 'Someone nearby needs help' : '$name needs help';
  }

  static String status(MeshSos s) => switch (s.state) {
        MeshSessionState.active => 'Not reached Saarthi yet. Phones nearby are passing it on.',
        MeshSessionState.acked => 'Saarthi has the alert. Authorities are told.',
        MeshSessionState.cancelled => 'Cancelled. Passing on that help is no longer needed.',
        MeshSessionState.cancelAcked => 'Cancelled.',
      };

  static String kind(int? code) => SosKind.fromCode(code).label;

  /// How far away: metres when both positions are known, else a rough range from signal strength.
  static String where(MeshSos s, ({double lat, double lon})? here) {
    final lat = s.lat;
    final lon = s.lon;
    if (lat != null && lon != null && here != null) return metres(distanceM(here.lat, here.lon, lat, lon));
    return distance(s.rssi);
  }

  /// Phones differ too much for more than three steps.
  static String distance(int? rssi) => switch (rssi) {
        null => 'Nearby',
        >= -70 => 'Within about 10 m',
        >= -85 => 'Within about 30 m',
        _ => 'Nearby',
      };

  static String metres(double m) =>
      m < 1000 ? '${(m / 10).round() * 10} m away' : '${(m / 1000).toStringAsFixed(1)} km away';

  static double distanceM(double lat1, double lon1, double lat2, double lon2) {
    const r = 6371000.0;
    double rad(double d) => d * math.pi / 180;
    final dLat = rad(lat2 - lat1);
    final dLon = rad(lon2 - lon1);
    final a = math.pow(math.sin(dLat / 2), 2) +
        math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.pow(math.sin(dLon / 2), 2);
    return 2 * r * math.asin(math.min(1, math.sqrt(a)));
  }
}
