import 'dart:math' as math;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:tourist_safety/features/map/map_camera.dart';

const _map = Size(360, 780);
const _padding = EdgeInsets.only(top: 110, bottom: 100);

/// Where the map draws [p] under [c]: the camera's target is the middle of what the padding leaves.
Offset _onScreen(LatLng p, CameraPosition c) {
  double y(double lat) => 0.5 - math.log(math.tan(math.pi / 4 + lat * math.pi / 360)) / (2 * math.pi);
  final world = 256 * math.pow(2, c.zoom);
  return Offset(
    _map.width / 2 + (p.longitude - c.target.longitude) / 360 * world,
    (_padding.top + _map.height - _padding.bottom) / 2 + (y(p.latitude) - y(c.target.latitude)) * world,
  );
}

void main() {
  test('one place stands in the middle of what the bar and the card leave free', () {
    const p = LatLng(11.41, 76.70);
    final c = cameraFor([p], map: _map, padding: _padding, covered: 400);
    final at = _onScreen(p, c);
    expect(c.zoom, 16);
    expect(at.dx, closeTo(180, 0.5));
    expect(at.dy, closeTo((110 + 380) / 2, 0.5));
  });

  test('every place of a wide and of a tall trip is above the card and below the bar', () {
    for (final points in [
      const [LatLng(12.97, 77.59), LatLng(11.35, 76.79), LatLng(11.41, 76.70)],
      const [LatLng(28.6, 77.2), LatLng(9.97, 76.28), LatLng(19.07, 72.87)],
      const [LatLng(11.4100, 76.7000), LatLng(11.4105, 76.7300)],
    ]) {
      final c = cameraFor(points, map: _map, padding: _padding, covered: 400);
      for (final p in points) {
        final at = _onScreen(p, c);
        expect(at.dx, inInclusiveRange(40, 320), reason: '$p at $at');
        expect(at.dy, inInclusiveRange(150, 340), reason: '$p at $at');
      }
    }
  });
}
