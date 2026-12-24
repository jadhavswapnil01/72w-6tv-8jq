import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/features/map/trip_lines.dart';
import 'package:tourist_safety/features/map/trip_map_model.dart';
import 'package:tourist_safety/features/map/trip_roads.dart';
import 'package:tourist_safety/features/trips/trip_plan.dart';

void main() {
  const color = Color(0xFF0F766E), grey = Color(0xFF6B7788);
  TripItem visit(String id, double lat, double lng, String start) => TripItem(
    id: id,
    kind: ItemKind.visit,
    place: TripSpot(name: id, lat: lat, lng: lng),
    start: start,
  );
  final items = [
    visit('a', 12.30, 76.65, '2026-12-25'),
    visit('b', 12.34, 76.65, '2026-12-25'),
    visit('c', 12.34, 76.69, '2026-12-26'),
  ];
  final ways = waysOf(items, DateTime(2026, 12, 26, 9));
  const road = RoadLeg(line: [LatLng(12.30, 76.65), LatLng(12.32, 76.66), LatLng(12.34, 76.65)], mode: 'DRIVE');

  test('trip roads are thin and dashed, without a white border; what is done is grey, today is strong', () {
    final lines = const MapLines(3).trip(
      TripMapModel.of(ways, [road, null], zoom: 12).lines,
      color: color,
      doneColor: grey,
    );
    expect(lines, hasLength(2), reason: 'one line a way');
    for (final l in lines) {
      expect(l.width, 3);
      expect(l.patterns, isNotEmpty);
    }
    expect({for (final l in lines) l.color.withValues(alpha: 1)}, {color, grey});
  });

  test('a road used twice is drawn once', () {
    final back = waysOf([...items.take(2), visit('d', 12.30, 76.65, '2026-12-25')], DateTime(2026, 12, 24));
    final home = RoadLeg(line: road.line.reversed.toList(), mode: 'DRIVE');
    expect(TripMapModel.of(back, [road, home], zoom: 13).lines, hasLength(1));
  });
}
