import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/plans/day_plan.dart';
import 'package:tourist_safety/features/trips/trip_plan.dart';

/// What a plan from the chat takes out of somebody's trip, and what it never touches.
void main() {
  test('only what the plan replaces leaves the trip', () {
    TripItem at(String id, String start) => TripItem(
      id: id,
      kind: ItemKind.visit,
      place: TripSpot(name: id),
      start: start,
    );
    final trip = TripPlan(
      items: [
        at('booking', '2026-12-25T10:00'),
        at('day_2026-12-25_p7', '2026-12-25T08:00'), // an earlier plan for this day
        at('day_2026-12-25_p8', '2026-12-25T17:00'),
        at('day_2026-12-24_p4', '2026-12-24T16:00'), // the day this plan has moved from
        at('day_2026-12-26_p9', '2026-12-26T09:00'),
      ],
    );
    final card = <String, Object?>{
      'type': 'day_timeline',
      'date': '2026-12-25',
      'replaces': ['day_2026-12-24_p4'],
      'stops': [
        {'key': 't:booking', 'name': 'booking', 'start': '10:00', 'end': '11:00', 'fixed': true, 'item_id': 'booking'},
        {'key': 'lunch', 'name': 'Lunch', 'start': '12:30', 'end': '13:15', 'kind': 'break'},
        {'key': 'p1', 'name': 'Old Fort', 'start': '13:30', 'end': '15:00'},
      ],
    };
    List<String> after(DateTime now, [DayCard? c]) => [for (final i in intoTrip(trip, c ?? card, now: now).items) i.id]..sort();

    expect(after(DateTime(2026, 12, 24, 9)), ['booking', 'day_2026-12-25_p1', 'day_2026-12-26_p9']);
    // What has begun by now stays, of the earlier plan too.
    expect(
      after(DateTime(2026, 12, 25, 9)),
      containsAll(<String>['booking', 'day_2026-12-24_p4', 'day_2026-12-25_p7', 'day_2026-12-26_p9']),
    );
    // Their own goes only when the plan says so, and they are asked first.
    final wet = {
      ...card,
      'instead': [
        {'item_id': 'booking', 'name': 'booking'},
      ],
    };
    expect(after(DateTime(2026, 12, 24, 9), wet), isNot(contains('booking')));
    expect([for (final i in touched(trip, wet, now: DateTime(2026, 12, 24, 9))) i.id], ['booking']);
    expect(touched(trip, card, now: DateTime(2026, 12, 24, 9)), isEmpty);
  });
}
