// Where the traveller is, for everything that answers questions: the position the guardian keeps, the town it is
// in, and when the phone was last there. A town without its time was the reason Saarthi took a place left hours ago
// for the present one.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/location/app_location.dart';
import '../../../core/location/location_service.dart' show LocationFix;
import '../../../core/net/connectivity_service.dart';

@immutable
class Whereabouts {
  const Whereabouts({this.at, this.city, this.candidates = const [], this.citySeenAt, this.left = false});

  static const unknown = Whereabouts();

  final LocationEstimate? at;

  /// The last town the phone was in.
  final String? city;

  /// Every name of that town (area, town, district): "Haveli" is still the Pune guide.
  final List<String> candidates;

  /// When the phone was last in [city]; null when that was before app version 3.1 kept it.
  final DateTime? citySeenAt;

  /// The phone is far from [city] now, and could not ask for the name of where it is (no internet on the way).
  final bool left;

  /// Up to this old, the town still says where they are.
  static const townStays = Duration(hours: 3);

  /// [city] while it is still where they are, else null.
  String? townNow([DateTime? now]) {
    final seen = citySeenAt;
    return !left && city != null && seen != null && (now ?? DateTime.now()).difference(seen) <= townStays ? city : null;
  }

  /// "The traveller is in or near Ooty." or "They were last seen in Ooty 9 hours ago; ..."; null when nothing is known.
  String? sentence([DateTime? now]) {
    if (city == null) return null;
    if (townNow(now) != null) return 'The traveller is in or near $city.';
    final seen = citySeenAt;
    final when = seen == null ? 'some time ago' : agoText((now ?? DateTime.now()).difference(seen));
    return 'They were last seen in $city $when; where they are now is not known.';
  }

  /// "9 hours ago", "2 days ago".
  static String agoText(Duration d) {
    if (d.inMinutes < 2) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes} minutes ago';
    if (d.inHours < 48) return d.inHours == 1 ? 'an hour ago' : '${d.inHours} hours ago';
    return '${d.inDays} days ago';
  }
}

class CityContext {
  CityContext._();

  static final instance = CityContext._();

  static const _cityKey = 'ai_last_city';
  static const _cellKey = 'ai_last_city_cell';
  static const _namesKey = 'ai_last_city_names';
  static const _seenKey = 'ai_last_city_seen';

  /// What is known about the place. [refresh]: the question is about here and now, so a position older than two
  /// minutes is asked for again first (cell towers and Wi-Fi, a few seconds at most).
  Future<Whereabouts> current({bool refresh = false}) async {
    LocationEstimate? at;
    try {
      at = await SaarthiCore.getLastEstimate();
    } catch (e) {
      debugPrint('[assistant] no position: $e');
    }
    if (refresh) {
      final p = await AppLocation.current(
        LocationNeed.approximate,
        maxAge: const Duration(minutes: 2),
        timeout: const Duration(seconds: 5),
      );
      if (p != null) {
        // The one that says more, not the newer one: a cell tower's guess does not push out the GPS of a minute ago.
        final best = LocationFix.best(
          LocationFix(lat: p.lat, lon: p.lon, accuracyM: p.accuracyM ?? 1000, at: p.at),
          at == null ? null : LocationFix.fromGuardian(at),
        );
        at = _estimate(best.lat, best.lon, best.accuracyM, best.at);
      }
    }
    if (at == null) {
      // First run: the guardian has no estimate yet, but the phone may know where it was.
      try {
        final last = await Geolocator.getLastKnownPosition();
        if (last != null) at = _estimate(last.latitude, last.longitude, last.accuracy, last.timestamp);
      } catch (e) {
        debugPrint('[assistant] last known position unavailable: $e');
      }
    }

    final prefs = await SharedPreferences.getInstance();
    var city = prefs.getString(_cityKey);
    var names = prefs.getStringList(_namesKey) ?? [?city];
    var seen = prefs.getInt(_seenKey), left = false;
    if (at != null) {
      final cell = '${(at.lat * 50).round()},${(at.lon * 50).round()}';
      if (city != null && cell == prefs.getString(_cellKey)) {
        // Still (or again) in the same town: seen there when this position was taken.
        if (at.atMs > (seen ?? 0)) await prefs.setInt(_seenKey, seen = at.atMs);
      } else if (!ConnectivityService.instance.current.offline) {
        final found = await _names(at.lat, at.lon);
        if (found.isNotEmpty) {
          city = found.first;
          names = found.toSet().toList();
          seen = at.atMs;
          await prefs.setString(_cityKey, city);
          await prefs.setString(_cellKey, cell);
          await prefs.setStringList(_namesKey, names);
          await prefs.setInt(_seenKey, seen);
        }
      }
      left = _far(at, prefs.getString(_cellKey));
    }
    return Whereabouts(
      at: at,
      city: city,
      left: left,
      candidates: left ? const [] : names,
      citySeenAt: seen == null ? null : DateTime.fromMillisecondsSinceEpoch(seen),
    );
  }

  /// The same for a question about what is nearest: listens for the exact place first (some seconds at most).
  Future<Whereabouts> exact() async {
    final p = await AppLocation.here();
    final known = await current();
    if (p == null) return known;
    return Whereabouts(
      at: _estimate(p.lat, p.lon, p.accuracyM, p.at),
      city: known.city,
      left: known.left,
      candidates: known.candidates,
      citySeenAt: known.citySeenAt,
    );
  }

  /// More than 20 km from where the town was looked up: outside even of a large one.
  static bool _far(LocationEstimate at, String? cell) {
    final c = [for (final n in (cell ?? '').split(',')) int.tryParse(n)];
    if (c.length != 2 || c.contains(null)) return false;
    return Geolocator.distanceBetween(at.lat, at.lon, c[0]! / 50, c[1]! / 50) > 20000 + at.accuracyM;
  }

  /// The names of the place, the town first.
  static Future<List<String>> _names(double lat, double lon) async {
    try {
      final marks = await Geocoding().placemarkFromCoordinates(lat, lon).timeout(const Duration(seconds: 5));
      final m = marks.firstOrNull;
      final town = [m?.locality, m?.subAdministrativeArea, m?.administrativeArea].map(_clean).nonNulls.firstOrNull;
      return [
        ?town,
        ...[m?.locality, m?.subLocality, m?.subAdministrativeArea, m?.administrativeArea].map(_clean).nonNulls,
      ];
    } catch (e) {
      debugPrint('[assistant] city lookup failed: $e');
      return const [];
    }
  }

  static String? _clean(String? n) => n == null || n.trim().isEmpty ? null : n.trim();

  static LocationEstimate _estimate(double lat, double lon, double? accuracyM, DateTime at) => LocationEstimate(
    lat: lat,
    lon: lon,
    accuracyM: accuracyM ?? 1000,
    source: EstimateSource.network,
    atMs: at.millisecondsSinceEpoch,
  );

  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    for (final k in [_cityKey, _cellKey, _namesKey, _seenKey]) {
      await prefs.remove(k);
    }
  }
}
