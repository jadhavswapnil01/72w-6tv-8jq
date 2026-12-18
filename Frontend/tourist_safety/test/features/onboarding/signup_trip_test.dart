import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/onboarding/signup_trip.dart';

void main() {
  DateTime d(int day) => DateTime(2026, 12, day);

  test('splitTrip gives whole days in order, extra days to the first stops', () {
    final r = splitTrip(DateTimeRange(start: d(20), end: d(25)), 2);
    expect(r.map((x) => [x.start.day, x.end.day]), [
      [20, 23],
      [23, 25],
    ]);
  });

  test('splitTrip: a day trip puts every stop on that day', () {
    final r = splitTrip(DateTimeRange(start: d(20), end: d(20)), 3);
    expect(r.every((x) => x.start.day == 20 && x.end.day == 20), isTrue);
  });

  test('splitTrip: the last stop always ends with the trip', () {
    final r = splitTrip(DateTimeRange(start: d(1), end: d(8)), 3);
    expect(r.last.end.day, 8);
    expect(r.first.start.day, 1);
  });

  test('planQuestion names cities with days and the picked sights', () {
    final q = SignupKickoff.planQuestion([
      {'name': 'Ooty', 'city': 'Ooty', 'date_range_start': '2026-12-20', 'date_range_end': '2026-12-22'},
      {'name': 'Botanical Garden', 'city': 'Ooty', 'is_ai_suggestion': true},
      {'name': 'Coonoor', 'city': 'Coonoor', 'date_range_start': '2026-12-22', 'date_range_end': '2026-12-23'},
    ]);
    expect(q, 'Plan my trip to Ooty (20 to 22 Dec) and Coonoor (22 to 23 Dec), day by day. Include Botanical Garden.');
  });

  test('planQuestion without dates asks for three days', () {
    expect(
      SignupKickoff.planQuestion([
        {'name': 'Ooty', 'city': 'Ooty'},
      ]),
      'Plan my trip to Ooty, day by day for 3 days.',
    );
  });
}
