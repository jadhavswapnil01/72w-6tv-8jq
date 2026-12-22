import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/features/map/trip_lines.dart';
import 'package:tourist_safety/features/map/trip_roads.dart';

void main() {
  const a = LatLng(12, 77), b = LatLng(11.4, 76.7), c = LatLng(11.3, 76.8);
  const road = RoadLeg(line: [a, LatLng(11.8, 76.9), b], mode: 'DRIVE');
  const color = Color(0xFF0F766E), grey = Color(0xFF6B7788);

  test('trip roads are thin and dashed, without a white border; done legs are grey', () {
    final lines = const MapLines(3).trip(
      [a, b, c],
      [road, null],
      when: [LegWhen.done, LegWhen.today],
      color: color,
      doneColor: grey,
    );
    expect(lines, hasLength(2), reason: 'one line a leg');
    for (final l in lines) {
      expect(l.width, 3);
      expect(l.patterns, isNotEmpty);
      expect(l.color.withValues(alpha: 1), isNot(Colors.white));
    }
    final byId = {for (final l in lines) l.polylineId.value: l};
    expect(byId['leg_0']!.points, road.line);
    expect(byId['leg_0']!.color.withValues(alpha: 1), grey);
    expect(byId['leg_1']!.points, [b, c]);
    expect(byId['leg_1']!.geodesic, isTrue);
    expect(byId['leg_1']!.color, color);
  });

  test('a leg is done once the day of arriving is over', () {
    final now = DateTime(2026, 12, 26, 1, 30);
    expect(legWhen({'date_range_start': '2026-12-25T00:00:00.000'}, now), LegWhen.done);
    expect(legWhen({'date_range_start': '2026-12-26'}, now), LegWhen.today);
    expect(legWhen({'date_range_start': '2026-12-27'}, now), LegWhen.coming);
    expect(legWhen({}, now), LegWhen.coming);
  });
}
