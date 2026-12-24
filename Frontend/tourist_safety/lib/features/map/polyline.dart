import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;

/// Google's encoded polyline format: about a fifth of the same points as JSON.
List<LatLng> decodePolyline(String s) {
  final out = <LatLng>[];
  var i = 0, lat = 0, lng = 0;
  int next() {
    var shift = 0, result = 0, b = 0;
    do {
      b = s.codeUnitAt(i++) - 63;
      result |= (b & 0x1f) << shift;
      shift += 5;
    } while (b >= 0x20 && i < s.length);
    return (result & 1) != 0 ? ~(result >> 1) : result >> 1;
  }

  while (i < s.length) {
    lat += next();
    if (i >= s.length) break;
    lng += next();
    out.add(LatLng(lat / 1e5, lng / 1e5));
  }
  return out;
}

String encodePolyline(Iterable<LatLng> points) {
  final out = StringBuffer();
  var lat = 0, lng = 0;
  void write(int d) {
    var v = d < 0 ? ~(d << 1) : d << 1;
    while (v >= 0x20) {
      out.writeCharCode((0x20 | (v & 0x1f)) + 63);
      v >>= 5;
    }
    out.writeCharCode(v + 63);
  }

  for (final p in points) {
    final a = (p.latitude * 1e5).round(), b = (p.longitude * 1e5).round();
    write(a - lat);
    write(b - lng);
    lat = a;
    lng = b;
  }
  return out.toString();
}
