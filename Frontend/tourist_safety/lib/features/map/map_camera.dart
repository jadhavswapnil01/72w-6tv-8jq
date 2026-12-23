import 'dart:math' as math;

import 'package:flutter/painting.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

/// The camera that shows all [points] in the part of a map its top bar and the card on it leave free; points close
/// together are not zoomed in on further than [maxZoom].
///
/// [map] is the size of the map view and [padding] what it is drawn with (its camera looks at the middle of what the
/// padding leaves). [covered] is the height of the card at the bottom, [margin] the room around the outermost points.
CameraPosition cameraFor(
  List<LatLng> points, {
  required Size map,
  EdgeInsets padding = EdgeInsets.zero,
  double covered = 0,
  double margin = 44,
  double maxZoom = 16,
}) {
  // The world as a square of 256 dp at zoom 0 (Web Mercator), 0 to 1 from the west and from the north.
  double x(double lng) => (lng + 180) / 360;
  double y(double lat) {
    final s = math.sin(lat.clamp(-85.0, 85.0) * math.pi / 180);
    return 0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi);
  }

  final xs = [for (final p in points) x(p.longitude)], ys = [for (final p in points) y(p.latitude)];
  final west = xs.reduce(math.min), east = xs.reduce(math.max);
  final north = ys.reduce(math.min), south = ys.reduce(math.max);

  final top = padding.top, bottom = map.height - math.max(covered, padding.bottom);
  final width = math.max(80.0, map.width - 2 * margin), height = math.max(80.0, bottom - top - 2 * margin);
  double fit(double room, double span) => span <= 0 ? maxZoom : math.log(room / (256 * span)) / math.ln2;
  final zoom = math.min(maxZoom, math.min(fit(width, east - west), fit(height, south - north))).clamp(2.0, 21.0);

  final looksAt = (top + map.height - padding.bottom) / 2, wanted = (top + bottom) / 2;
  final cy = (north + south) / 2 + (looksAt - wanted) / (256 * math.pow(2, zoom));
  final n = math.pi * (1 - 2 * cy);
  return CameraPosition(
    target: LatLng(math.atan((math.exp(n) - math.exp(-n)) / 2) * 180 / math.pi, (west + east) / 2 * 360 - 180),
    zoom: zoom,
  );
}
