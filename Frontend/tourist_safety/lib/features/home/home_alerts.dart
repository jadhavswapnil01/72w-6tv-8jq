/// Alerts for home: what the phone has saved from the server (authority alerts and danger zones,
/// see SSEManager and the map's sync), active now, most important first.
library;

import 'dart:math' as math;

import '../../core/location/geo.dart';
import '../../core/time/server_time.dart';

export '../../core/time/server_time.dart' show parseServerTime;

enum AlertLevel { high, medium, low }

/// HIGH and CRITICAL are "high" everywhere (Home, map circles, map card).
AlertLevel alertLevelOfRisk(Object? risk) => switch (risk?.toString().toUpperCase()) {
      'HIGH' || 'CRITICAL' => AlertLevel.high,
      'MEDIUM' => AlertLevel.medium,
      _ => AlertLevel.low,
    };


class HomeAlert {
  const HomeAlert({
    required this.id,
    required this.title,
    required this.summary,
    required this.level,
    required this.fromAuthority,
    required this.category,
    this.city,
    this.lat,
    this.lng,
    this.radius,
    this.issued,
    this.expires,
  });

  final String id;
  final String title;
  final String summary;
  final AlertLevel level;

  /// Issued by police or another authority (not inferred from news).
  final bool fromAuthority;
  final String category;
  final String? city;
  final double? lat;
  final double? lng;
  final int? radius;
  final DateTime? issued;
  final DateTime? expires;

  static const _placeholder = 'Authority Alert';

  static HomeAlert? fromRow(Map<String, Object?> r) {
    final id = r['id']?.toString();
    final title = (r['title'] as String?)?.trim();
    if (id == null || id.isEmpty || title == null || title.isEmpty) return null;
    final category = (r['category'] as String?) ?? 'unknown';
    String? clean(Object? s) {
      final t = (s as String?)?.trim();
      // The analyzer's own fallback note (older alerts carry it) is not something to show people.
      return t == null || t.isEmpty || t == _placeholder || t.startsWith('LLM error') ? null : t;
    }

    final authority = category.startsWith('authority');
    return HomeAlert(
      id: id,
      title: title,
      summary: clean(r['description']) ?? clean(r['reasoning']) ?? (authority ? 'Issued by the local authority' : ''),
      level: alertLevelOfRisk(r['risk_level']),
      fromAuthority: authority,
      category: category,
      city: r['city'] as String?,
      lat: (r['latitude'] as num?)?.toDouble(),
      lng: (r['longitude'] as num?)?.toDouble(),
      radius: (r['radius'] as num?)?.toInt(),
      issued: parseServerTime(r['created_at']),
      expires: parseServerTime(r['expires_at']),
    );
  }

  /// Happened once and is over.
  bool get past => category == 'past';

  /// Has no place to keep away from (a scam by phone, an illness going round): never drawn on a map.
  bool get note => category == 'note';

  /// Told as information, not as a warning.
  bool get goodToKnow => past || note;

  bool activeAt(DateTime now) => expires == null || expires!.isAfter(now);

  /// Km from ([fromLat],[fromLng]) to the EDGE of this alert's area (0 inside it); null when the
  /// alert has no real position (the DB stores 0,0 for those).
  double? kmFrom(double fromLat, double fromLng) {
    final a = lat, b = lng;
    if (a == null || b == null || (a == 0 && b == 0)) return null;
    const r = 6371.0;
    final dLat = (a - fromLat) * math.pi / 180, dLon = (b - fromLng) * math.pi / 180;
    final h = math.pow(math.sin(dLat / 2), 2) +
        math.cos(fromLat * math.pi / 180) * math.cos(a * math.pi / 180) * math.pow(math.sin(dLon / 2), 2);
    final km = 2 * r * math.asin(math.min(1.0, math.sqrt(h)));
    return math.max(0.0, km - (radius ?? 0) / 1000);
  }
}

/// The alerts home shows: active ones near the user, authority first, then the more serious, then
/// the newest; what is only good to know comes last. With an origin, alerts further than [withinKm] are dropped; an alert without a
/// position is kept only when an authority issued it (it cannot be placed, but it is official).
List<HomeAlert> pickHomeAlerts(
  Iterable<Map<String, Object?>> rows, {
  required DateTime now,
  int max = 5,
  double? originLat,
  double? originLng,
  double withinKm = 30,
}) {
  final alerts = [
    for (final r in rows)
      if (HomeAlert.fromRow(r) case final a? when a.activeAt(now) && _near(a, originLat, originLng, withinKm)) a,
  ];
  alerts.sort((a, b) {
    if (a.goodToKnow != b.goodToKnow) return a.goodToKnow ? 1 : -1;
    if (a.fromAuthority != b.fromAuthority) return a.fromAuthority ? -1 : 1;
    if (a.level != b.level) return a.level.index - b.level.index;
    final at = a.issued?.millisecondsSinceEpoch ?? 0, bt = b.issued?.millisecondsSinceEpoch ?? 0;
    return bt - at;
  });
  return alerts.take(max).toList();
}

bool _near(HomeAlert a, double? lat, double? lng, double withinKm) {
  if (lat == null || lng == null) return true;
  final km = a.kmFrom(lat, lng);
  return km == null ? a.fromAuthority : km <= withinKm;
}

/// Metres from (lat, lon) to the edge of [a]'s circle (0 inside it); null when the alert has no position.
double? edgeDistanceM(HomeAlert a, double lat, double lon) {
  final aLat = a.lat, aLng = a.lng;
  if (aLat == null || aLng == null || (aLat == 0 && aLng == 0)) return null;
  final d = distanceM(lat, lon, aLat, aLng) - (a.radius ?? 100);
  return d < 0 ? 0 : d;
}

/// Alerts worth listing where the user is: within [withinM] of the zone's edge. An authority notice
/// with no position (city-wide) is kept; an unpositioned inferred alert is not.
List<HomeAlert> alertsNear(List<HomeAlert> alerts, {required double lat, required double lon, double withinM = 25000}) => [
      for (final a in alerts)
        if (switch (edgeDistanceM(a, lat, lon)) { final d? => d <= withinM, null => a.fromAuthority }) a,
    ];

/// Alerts close enough to act on now: inside the zone or within [withinM] of it. A coarse position
/// widens that a little (half the accuracy, at most 1 km) so approximate tracking does not hide a
/// zone the user is standing next to, but a zone 500 km away never counts. What is only good to know is no danger, however near.
List<HomeAlert> urgentAlerts(
  List<HomeAlert> alerts, {
  required double lat,
  required double lon,
  double accuracyM = 0,
  double withinM = 1500,
}) {
  final slack = (accuracyM * 0.5).clamp(0, 1000).toDouble();
  return [
    for (final a in alerts)
      if (edgeDistanceM(a, lat, lon) case final d? when !a.goodToKnow && d <= withinM + slack) a,
  ];
}
