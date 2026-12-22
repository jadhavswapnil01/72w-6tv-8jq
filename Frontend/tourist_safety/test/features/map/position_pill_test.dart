import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/core/location/location_service.dart';
import 'package:tourist_safety/core/location/position_pill.dart';

void main() {
  final now = DateTime(2026, 12, 26, 14);
  LocationFix fix(double m, [int minutes = 0]) =>
      LocationFix(lat: 11.4, lon: 76.7, accuracyM: m, at: now.subtract(Duration(minutes: minutes)));

  test('the pill says how exact, from what, and how old', () {
    expect(PositionPill.wordsFor(fix(12), now: now), 'Exact, 12 m');
    expect(PositionPill.wordsFor(fix(12, 25), now: now), 'Within 12 m, 25 min ago');
    expect(PositionPill.wordsFor(fix(800), now: now), 'About 800 m, cell towers');
    expect(PositionPill.wordsFor(fix(2400), now: now), 'About 2.4 km, cell towers');
    expect(PositionPill.wordsFor(fix(300), now: now), 'About 300 m, Wi-Fi');
    expect(PositionPill.wordsFor(fix(72), now: now), 'Within 72 m');
    expect(PositionPill.wordsFor(fix(12), onlyApproximate: true, now: now), 'About 12 m');
  });
}
