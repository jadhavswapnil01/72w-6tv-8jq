// lib/features/guardian/area_name.dart
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geocoding/geocoding.dart';

/// A ~0.5 km grid cell, so one name lookup serves everything in it.
typedef AreaKey = (int, int);

AreaKey areaKey(double lat, double lon) => ((lat * 200).round(), (lon * 200).round());

/// "Malviya Nagar, Jaipur" for the safety card's "where" row (the native score has no place name).
/// Null offline or where the phone has no geocoder; the card then simply omits the row.
final areaNameProvider = FutureProvider.autoDispose.family<String?, AreaKey>((ref, key) async {
  ref.keepAlive();
  try {
    final marks = await Geocoding().placemarkFromCoordinates(key.$1 / 200, key.$2 / 200).timeout(const Duration(seconds: 6));
    if (marks.isEmpty) return null;
    final m = marks.first;
    final parts = <String>[];
    for (final n in [m.subLocality, m.locality, m.subAdministrativeArea]) {
      final t = n?.trim();
      if (t != null && t.isNotEmpty && !parts.contains(t)) parts.add(t);
      if (parts.length == 2) break;
    }
    return parts.isEmpty ? null : parts.join(', ');
  } catch (_) {
    return null;
  }
});
