import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/map/journey_sheet.dart';
import 'package:tourist_safety/features/trips/trip_plan.dart';

void main() {
  final wed = DateTime(2026, 12, 23), thu = DateTime(2026, 12, 24), fri = DateTime(2026, 12, 25);

  test('a night train is told once as leaving and once as arriving', () {
    final it = TripItem.fromJson({
      'id': 't',
      'kind': 'travel',
      'mode': 'train',
      'from': {'name': 'Pune'},
      'to': {'name': 'Ernakulam'},
      'start': '2026-12-23T18:45',
      'end': '2026-12-24T17:10',
    });
    expect(journeyLine(it, wed), (time: '6:45 pm', facts: 'From Pune · arrives 5:10 pm Thu'));
    expect(journeyLine(it, thu), (time: '5:10 pm', facts: 'Arrives from Pune'));
  });

  test('a hotel shows its nights, then where the traveller sleeps, then the way out', () {
    final it = TripItem.fromJson({
      'id': 's',
      'kind': 'stay',
      'place': {'name': 'Sea Breeze'},
      'start': '2026-12-23',
      'end': '2026-12-25T10:00',
    });
    expect(journeyLine(it, wed).facts, contains('2 nights'));
    expect(journeyLine(it, thu).time, 'Tonight');
    expect(journeyLine(it, fri), (time: '10:00 am', facts: 'Check out'));
  });

  test('a visit without a clock says so, and names its town only when it is another one', () {
    final it = TripItem.fromJson({
      'id': 'v',
      'kind': 'visit',
      'place': {'name': 'Tea Museum', 'city': 'Munnar'},
      'start': '2026-12-23',
    });
    expect(journeyLine(it, wed, city: 'Munnar'), (time: 'Any time', facts: ''));
    expect(journeyLine(it, wed, city: 'Kochi').facts, 'Munnar');
  });
}
