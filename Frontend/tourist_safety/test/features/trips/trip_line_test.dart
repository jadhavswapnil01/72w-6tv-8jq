import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/trips/trip_line.dart';
import 'package:tourist_safety/features/trips/trip_plan.dart';

TripPlan _plan(List<Map<String, Object?>> items) => TripPlan.fromJson({'rev': 1, 'items': items});

void main() {
  final now = DateTime(2026, 12, 20, 9, 0);

  test('the next step, then the journey under way, then the place after it', () {
    final notes = tripNotes(
      _plan([
        {'id': 'a', 'kind': 'travel', 'mode': 'bus', 'to': {'name': 'Coonoor bus stand', 'city': 'Coonoor'},
         'start': '2026-12-20T10:15', 'end': '2026-12-20T11:30'},
        {'id': 'b', 'kind': 'visit', 'place': {'name': "Sim's Park"}, 'start': '2026-12-20T12:00'},
        {'id': 'c', 'kind': 'visit', 'place': {'name': 'No time here'}, 'start': '2026-12-20'},
      ]),
      now,
    );
    expect(notes.map((n) => n.kind), ['next', 'now', 'next']);
    expect(notes[0].text, 'Next: Bus to Coonoor · 10:15 am');
    expect(notes[0].until, DateTime(2026, 12, 20, 10, 15));
    expect(notes[1].text, 'Bus to Coonoor · arrives 11:30 am');
    expect(notes[1].from, DateTime(2026, 12, 20, 10, 15));
    expect(notes[2].text, "Next: Sim's Park · 12:00 pm");
    expect(notes[2].from, DateTime(2026, 12, 20, 11, 30));
    expect(notes[2].until, DateTime(2026, 12, 20, 12, 20));
  });

  test('past steps are skipped and another day is named', () {
    final notes = tripNotes(
      _plan([
        {'id': 'a', 'kind': 'visit', 'place': {'name': 'Rose Garden'}, 'start': '2026-12-20T07:00'},
        {'id': 'b', 'kind': 'travel', 'mode': 'train', 'number': '12671', 'to': {'name': 'Bengaluru'},
         'start': '2026-12-21T06:15'},
      ]),
      now,
    );
    expect(notes.single.text, 'Next: Train 12671 to Bengaluru · Mon 6:15 am');
  });
}
