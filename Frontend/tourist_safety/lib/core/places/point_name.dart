import 'package:flutter/foundation.dart';
import 'package:geocoding/geocoding.dart' show Geocoding;

/// What the phone's own geocoder calls a point: a building, a road or an area; the area around it; its town.
typedef PointName = ({String? name, String? area, String? city});

/// House numbers and plus codes ("12/4", "CM6X+2Q Ooty") tell nobody where a place is.
final _code = RegExp(r'^([\d\s/,.\-]+[A-Za-z]?|[23456789CFGHJMPQRVWX]{4,8}\+[23456789CFGHJMPQRVWX]{2,3}.*)$');

String? _clean(String? s) {
  final t = s?.trim() ?? '';
  return t.isEmpty || _code.hasMatch(t) || t.toLowerCase().startsWith('unnamed') ? null : t;
}

/// All nulls without internet or where nothing is known.
Future<PointName> pointName(double lat, double lng) async {
  try {
    final marks = await Geocoding().placemarkFromCoordinates(lat, lng).timeout(const Duration(seconds: 6));
    if (marks.isEmpty) return (name: null, area: null, city: null);
    final m = marks.first;
    final city = _clean(m.locality) ?? _clean(m.subAdministrativeArea) ?? _clean(m.administrativeArea);
    final area = _clean(m.subLocality) ?? _clean(m.thoroughfare);
    final name = _clean(m.name) ?? _clean(m.thoroughfare) ?? area;
    return (name: name, area: area == name ? null : area, city: city);
  } catch (e) {
    debugPrint('[places] no name for the point: $e');
    return (name: null, area: null, city: null);
  }
}
