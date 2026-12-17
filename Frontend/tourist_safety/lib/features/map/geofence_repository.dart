// lib/features/map/geofence_repository.dart
//
// Danger zones are fetched around WHERE THE USER IS and around each upcoming destination, not by
// itinerary city. The local DB (geofences table) stays the single source of truth: this class only
// writes to it, screens listen to DatabaseService.geofenceChanges.
//
// Server contract used (see README "Backend"):
//   POST /geofencing/nearby   {"points":[{"lat":..,"lng":..,"radius_km":..}, ...]}  -> [zone, ...]
// Until the server has it (404/405/501) this falls back to GET /geofencing/by-cities with the
// itinerary cities + the city the phone is in (reverse geocoded; needs the `geocoding` package).
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:saarthi_core/saarthi_core.dart' show SaarthiCore, TripPlace;

import '../../core/location/location_service.dart';
import '../../services/api_service.dart';
import '../../services/database_service.dart';
import '../../utils/trip_dates.dart';
import '../alerts/area_alerts.dart';
import 'zones_v2.dart';

class GeofenceRepository {
  GeofenceRepository._();
  static final GeofenceRepository instance = GeofenceRepository._();

  static const _minGap = Duration(minutes: 5);
  static const _maxPoints = 12;

  final _api = ApiService();
  final _db = DatabaseService();

  bool _nearbyMissing = false;
  DateTime? _lastOk;
  Future<void>? _running;
  ({double lat, double lon, String city})? _geocoded;

  /// Fetch zones for the user's position and upcoming destinations and mirror them into the DB.
  /// Cheap to call often: throttled to one real fetch per 5 minutes unless [force].
  Future<void> syncAround({
    LocationFix? fix,
    List<Map<String, dynamic>>? itinerary,
    bool force = false,
  }) {
    if (_running != null) return _running!;
    if (!force && _lastOk != null && DateTime.now().difference(_lastOk!) < _minGap) return Future.value();
    return _running = _sync(fix, itinerary).whenComplete(() => _running = null);
  }

  Future<void> _sync(LocationFix? givenFix, List<Map<String, dynamic>>? givenItinerary) async {
    try {
      final loc = LocationService.instance;
      final fix = givenFix ?? loc.lastFix.value ?? await loc.ambient(maxAge: const Duration(minutes: 30));
      final dests = givenItinerary ?? await _itineraryFromDb();
      final upcoming = [
        for (final d in dests)
          if (tripPhaseOf(d['date_range_start'], d['date_range_end']) != TripPhase.past) d,
      ];

      unawaited(_tellCoreTripPlaces(upcoming));
      // Zones v2 (real shapes and times) for where the traveller is and is going.
      unawaited(ZonesV2Store.instance.syncAround([
        if (fix != null) (fix.lat, fix.lon),
        for (final d in upcoming)
          if (d['latitude'] is num && d['longitude'] is num)
            ((d['latitude'] as num).toDouble(), (d['longitude'] as num).toDouble()),
      ]));
      // Area alerts v2: the server watches roughly here and the trip's stops, and pushes what matters.
      unawaited(AreaAlerts.instance.update(lat: fix?.lat, lng: fix?.lon, trip: upcoming));

      List<Map<String, dynamic>>? zones;
      final points = _points(fix, upcoming);
      if (points.isNotEmpty && !_nearbyMissing) {
        try {
          zones = await _api.getGeofencesNearby([for (final p in points) p.toJson()]);
        } on ApiException catch (e) {
          if (e.statusCode == 404 || e.statusCode == 405 || e.statusCode == 501) {
            _nearbyMissing = true; // server has no such endpoint yet: use cities from now on
          } else {
            rethrow;
          }
        }
      }
      zones ??= await _byCities(await _cities(fix, upcoming));
      if (zones == null) return; // nothing to ask about (no position, no itinerary)

      final rows = <Map<String, Object?>>[
        for (final z in zones) if (_row(z) case final r?) r,
      ];
      await _db.replaceServerGeofences(rows);
      _lastOk = DateTime.now();
      debugPrint('[zones] synced ${rows.length} zones');
    } catch (e) {
      debugPrint('[zones] sync failed (cache stays): $e');
    }
  }

  /// The upcoming stops, so the core can fetch their offline cell packs ahead of the trip.
  Future<void> _tellCoreTripPlaces(List<Map<String, dynamic>> dests) async {
    try {
      await SaarthiCore.setTripPlaces([
        for (final (i, d) in dests.indexed)
          if (d['latitude'] is num && d['longitude'] is num)
            TripPlace(
              name: ((d['city'] as String?) ?? '').trim(),
              lat: (d['latitude'] as num).toDouble(),
              lon: (d['longitude'] as num).toDouble(),
              order: i,
            ),
      ]);
    } catch (e) {
      debugPrint('[zones] trip places: $e');
    }
  }

  Future<List<Map<String, dynamic>>> _itineraryFromDb() async {
    final user = await _db.getUserProfile();
    return user?.id == null ? const [] : await _db.getDestinations(user!.id!);
  }

  List<ZoneQuery> _points(LocationFix? fix, List<Map<String, dynamic>> dests) {
    final out = <ZoneQuery>[];
    void add(double? lat, double? lng, double km) {
      if (lat == null || lng == null || (lat == 0 && lng == 0) || out.length >= _maxPoints) return;
      for (final q in out) {
        if (Geolocator.distanceBetween(q.lat, q.lng, lat, lng) < 10000) return; // already covered
      }
      out.add(ZoneQuery(lat, lng, km));
    }

    if (fix != null) add(fix.lat, fix.lon, 30);
    for (final d in dests) {
      add((d['latitude'] as num?)?.toDouble(), (d['longitude'] as num?)?.toDouble(), 25);
    }
    return out;
  }

  Future<Set<String>> _cities(LocationFix? fix, List<Map<String, dynamic>> dests) async {
    final cities = <String>{
      for (final d in dests)
        if ((d['city'] as String?)?.trim().isNotEmpty ?? false) (d['city'] as String).trim(),
    };
    if (fix != null) {
      final here = await _cityAt(fix.lat, fix.lon);
      if (here != null) cities.add(here);
    }
    return cities;
  }

  Future<String?> _cityAt(double lat, double lon) async {
    final g = _geocoded;
    if (g != null && Geolocator.distanceBetween(g.lat, g.lon, lat, lon) < 5000) return g.city;
    try {
      final marks = await Geocoding().placemarkFromCoordinates(lat, lon);
      final m = marks.isEmpty ? null : marks.first;
      final city = [m?.locality, m?.subAdministrativeArea].firstWhere((s) => s != null && s.isNotEmpty, orElse: () => null);
      if (city != null) _geocoded = (lat: lat, lon: lon, city: city);
      return city;
    } catch (_) {
      return null; // no geocoder on this phone, or offline
    }
  }

  Future<List<Map<String, dynamic>>?> _byCities(Set<String> cities) async {
    if (cities.isEmpty) return null;
    return _api.getGeofencesByCities(cities.toList());
  }

  /// Server zone (lat/lng) -> DB row (latitude/longitude). Rows without a real position are dropped.
  Map<String, Object?>? _row(Map<String, dynamic> g) {
    final lat = ((g['lat'] ?? g['latitude']) as num?)?.toDouble();
    final lng = ((g['lng'] ?? g['longitude']) as num?)?.toDouble();
    final id = (g['id'] ?? g['alert_id'])?.toString();
    if (id == null || lat == null || lng == null || (lat == 0 && lng == 0)) return null;
    final now = DateTime.now().toIso8601String();
    return {
      'id': id,
      'title': g['title']?.toString() ?? 'Danger zone',
      'description': g['description'],
      'latitude': lat,
      'longitude': lng,
      'radius': (g['radius'] as num?)?.round() ?? 100,
      'severity_score': (g['severity_score'] as num?)?.toDouble() ?? 0.0,
      'risk_level': g['risk_level'] ?? g['severity'] ?? 'MEDIUM',
      'category': g['category'] ?? 'unknown',
      'city': g['city'],
      'reasoning': g['reasoning'],
      'created_at': g['created_at']?.toString() ?? now,
      'expires_at': g['expires_at']?.toString(),
      'cached_at': now,
    };
  }
}

class ZoneQuery {
  const ZoneQuery(this.lat, this.lng, this.radiusKm);
  final double lat;
  final double lng;
  final double radiusKm;
  Map<String, dynamic> toJson() => {'lat': lat, 'lng': lng, 'radius_km': radiusKm};
}
