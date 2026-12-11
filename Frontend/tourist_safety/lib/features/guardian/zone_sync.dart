// lib/features/guardian/zone_sync.dart
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/location/app_location.dart';
import '../../core/location/geo.dart';
import '../../services/api_service.dart';
import '../../services/database_service.dart';
import '../ai/assistant/city_context.dart';

/// Keeps the cached danger zones around where the user IS (not only the itinerary's cities).
/// Asks `GET /geofencing/nearby?lat&lng&radius_km`; where the server has no such endpoint it falls
/// back to the city the phone is in (`/geofencing/by-cities`), which works with today's backend.
abstract final class ZoneSync {
  static const radiusKm = 25.0;
  static const _moveM = 8000.0;
  static const _maxAge = Duration(hours: 6);
  static final _running = <String>{};

  /// Saves server geofences (any of the server's key spellings) into the local cache.
  static Future<void> cacheServerGeofences(Iterable<Map<String, dynamic>> zones) async {
    final db = DatabaseService();
    for (final g in zones) {
      try {
        final lat = ((g['lat'] ?? g['latitude']) as num?)?.toDouble();
        final lng = ((g['lng'] ?? g['lon'] ?? g['longitude']) as num?)?.toDouble();
        if (g['id'] == null || lat == null || lng == null) continue;
        await db.saveGeofence(
          id: g['id'].toString(),
          title: (g['title'] as String?) ?? 'Danger zone',
          description: g['description'] as String?,
          latitude: lat,
          longitude: lng,
          radius: (g['radius'] as num?)?.toInt() ?? 100,
          severityScore: (g['severity_score'] as num?)?.toDouble() ?? 0.0,
          riskLevel: (g['risk_level'] as String?) ?? 'MEDIUM',
          category: (g['category'] as String?) ?? 'unknown',
          city: g['city'] as String?,
          reasoning: g['reasoning'] as String?,
          createdAt: g['created_at']?.toString(),
          expiresAt: g['expires_at']?.toString(),
        );
      } catch (e) {
        debugPrint('[zones] skipped a zone: $e');
      }
    }
  }

  /// Fetches and caches zones around ([lat], [lon]) unless that was done recently nearby.
  /// [markKey] keeps separate "last synced" marks (the user's place, the map's viewport).
  static Future<bool> syncAround({
    required double lat,
    required double lon,
    String markKey = 'user',
    bool force = false,
  }) async {
    if (!_running.add(markKey)) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      final lastAt = prefs.getInt('zone_sync_${markKey}_at');
      final lastLat = prefs.getDouble('zone_sync_${markKey}_lat');
      final lastLon = prefs.getDouble('zone_sync_${markKey}_lon');
      if (!force && lastAt != null && lastLat != null && lastLon != null) {
        final fresh = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(lastAt)) < _maxAge;
        if (fresh && distanceM(lastLat, lastLon, lat, lon) < _moveM) return false;
      }
      List<Map<String, dynamic>> zones;
      try {
        zones = await ApiService().getGeofencesNear(lat, lon, radiusKm: radiusKm);
      } on ApiException catch (e) {
        // 404/405: no such route. 422: a /{id} route swallowed "nearby". Either way, use the city.
        if (e.statusCode != 404 && e.statusCode != 405 && e.statusCode != 422) rethrow;
        final city = (await CityContext.instance.current()).city;
        if (city == null) return false;
        zones = await ApiService().getGeofencesByCities([city]);
      }
      await DatabaseService().clearExpiredGeofences();
      await cacheServerGeofences(zones);
      await prefs.setInt('zone_sync_${markKey}_at', DateTime.now().millisecondsSinceEpoch);
      await prefs.setDouble('zone_sync_${markKey}_lat', lat);
      await prefs.setDouble('zone_sync_${markKey}_lon', lon);
      return true;
    } catch (e) {
      debugPrint('[zones] sync around failed: $e');
      return false;
    } finally {
      _running.remove(markKey);
    }
  }

  /// Zones around the guardian's last position (no GPS, no permission prompt).
  static Future<void> maybeSyncNearUser() async {
    final p = await AppLocation.current(LocationNeed.ambient, maxAge: const Duration(hours: 12));
    if (p == null) return;
    await syncAround(lat: p.lat, lon: p.lon);
  }
}
