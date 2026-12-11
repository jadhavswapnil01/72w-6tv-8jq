// FULL REPLACEMENT -> lib/features/ai/assistant/city_context.dart
//
// Changes vs. the old file:
//  * keeps ALL place names the geocoder returns (`candidates`), not just the first one, so
//    "Pimpri-Chinchwad" / "Haveli" / "Pune City" can still be matched to the Pune guide;
//  * falls back to the phone's last known position (Geolocator) when the guardian has not
//    produced an estimate yet (first run);
//  * the record gained a `candidates` field; `at` and `city` are unchanged.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/net/connectivity_service.dart';

class CityContext {
  CityContext._();

  static final instance = CityContext._();

  static const _cityKey = 'ai_last_city';
  static const _cellKey = 'ai_last_city_cell';
  static const _namesKey = 'ai_last_city_names';

  Future<({LocationEstimate? at, String? city, List<String> candidates})>
  current() async {
    LocationEstimate? at;
    try {
      at = await SaarthiCore.getLastEstimate();
    } catch (e) {
      debugPrint('[assistant] no position: $e');
    }
    double? lat = at?.lat;
    double? lon = at?.lon;
    if (lat == null || lon == null) {
      // First run: the guardian has no estimate yet, but the OS may know where the phone is.
      try {
        final last = await Geolocator.getLastKnownPosition();
        lat = last?.latitude;
        lon = last?.longitude;
      } catch (e) {
        debugPrint('[assistant] last known position unavailable: $e');
      }
    }

    final prefs = await SharedPreferences.getInstance();
    var city = prefs.getString(_cityKey);
    var names = prefs.getStringList(_namesKey) ?? [if (city != null) city];
    if (lat != null &&
        lon != null &&
        !ConnectivityService.instance.current.offline) {
      final cell = '${(lat * 50).round()},${(lon * 50).round()}';
      if (cell != prefs.getString(_cellKey) || city == null) {
        try {
          final marks = await Geocoding()
              .placemarkFromCoordinates(lat, lon)
              .timeout(const Duration(seconds: 5));
          final mark = marks.isEmpty ? null : marks.first;
          String? clean(String? n) =>
              n == null || n.trim().isEmpty ? null : n.trim();
          final found = <String>[
            for (final n in [
              mark?.locality,
              mark?.subLocality,
              mark?.subAdministrativeArea,
              mark?.administrativeArea,
            ])
              ?clean(n),
          ];
          final primary =
              clean(mark?.locality) ??
              clean(mark?.subAdministrativeArea) ??
              clean(mark?.administrativeArea);
          if (primary != null) {
            city = primary;
            names = found;
            await prefs.setString(_cityKey, city);
            await prefs.setString(_cellKey, cell);
            await prefs.setStringList(_namesKey, names);
          }
        } catch (e) {
          debugPrint('[assistant] city lookup failed: $e');
        }
      }
    }
    return (at: at, city: city, candidates: names);
  }

  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_cityKey);
    await prefs.remove(_cellKey);
  }
}
