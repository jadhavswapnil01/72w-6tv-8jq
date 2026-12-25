import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/trips/day_groups.dart';
import 'package:tourist_safety/features/trips/trip_next_up.dart';
import 'package:tourist_safety/features/trips/trip_plan.dart';

TripItem visit(String id, String? start, [String? end]) => TripItem(id: id, kind: ItemKind.visit, start: start, end: end);

final plan = TripPlan(
  items: [
    const TripItem(id: 'train', kind: ItemKind.travel, start: '2026-12-21T21:30', end: '2026-12-22T06:10'),
    const TripItem(id: 'hotel', kind: ItemKind.stay, start: '2026-12-22', end: '2026-12-25'),
    visit('lake', '2026-12-22T11:00'),
    visit('garden', '2026-12-23T10:00', '2026-12-23T12:00'),
    visit('tea', '2026-12-23T16:30'),
    visit('peak', '2026-12-24T09:00'),
    const TripItem(id: 'home', kind: ItemKind.travel, start: '2026-12-25T14:00'),
    visit('someday', null),
  ],
);

DayGroups at(String now) => groupDays(plan.byDay(), DateTime.parse(now));
List<String> ids(List<TripItem> items) => [for (final i in items) i.id];
List<List<String>> days(List<(DateTime, List<TripItem>)> g) => [for (final (_, items) in g) ids(items)];

void main() {
  test('today comes first, coming days next, earlier days last and closed', () {
    final g = at('2026-12-23T13:00');
    expect(ids(g.today), ['garden', 'tea', 'hotel'], reason: 'the hotel that is still booked belongs to today');
    expect(days(g.coming), [['peak'], ['home']]);
    expect(days(g.earlier), [['train'], ['lake']]);
    expect(g.underWay, isTrue);
  });

  test('the overnight train belongs to the morning it arrives, the hotel to the day it is left', () {
    expect(ids(at('2026-12-22T05:00').today), ['train', 'hotel', 'lake']);
    expect(ids(at('2026-12-25T08:00').today), ['hotel', 'home']);
  });

  test('before the trip nothing is earlier', () {
    final g = at('2026-12-19T09:00');
    expect(g.today, isEmpty);
    expect(g.earlier, isEmpty);
    expect(g.coming.length, 5);
    expect(g.underWay, isFalse);
  });

  test('a day without plans is free during a trip, not between two trips', () {
    DayGroups two(String second) => groupDays(
      TripPlan(items: [visit('a', '2026-12-21T10:00'), visit('b', second)]).byDay(),
      DateTime.parse('2026-12-22T09:00'),
    );
    expect(two('2026-12-24T10:00').freeDay, isTrue);
    expect(two('2027-01-12T10:00').underWay, isFalse);
  });

  test('during a stay the next visit is next, not the hotel; the hotel is where they are', () {
    TripItem? next(String t) => nextItem(plan.items, DateTime.parse(t));
    TripItem? on(String t) => itemOnNow(plan.items, DateTime.parse(t));
    expect((on('2026-12-23T13:00')?.id, next('2026-12-23T13:00')?.id), ('hotel', 'tea'));
    expect((on('2026-12-23T10:30')?.id, next('2026-12-23T10:30')?.id), ('garden', 'garden'));
    expect(nextItem(plan.items, DateTime.parse('2026-12-23T10:30'), after: plan.items[3])?.id, 'tea');
    expect(on('2026-12-22T05:00')?.id, 'train', reason: 'in the train, though the hotel is booked from that day');
    expect(on('2026-12-25T12:00'), isNull, reason: 'checked out');
    final all = TripPlan(items: [visit('market', '2026-12-22')]);
    expect(nextItem(all.items, DateTime.parse('2026-12-22T15:00'))?.id, 'market', reason: 'any time that day');
    expect(itemOnNow(all.items, DateTime.parse('2026-12-22T15:00')), isNull);
  });

  test('a train at two in the night comes before what can be done on any of these days', () {
    final items = [
      visit('someday', '2026-12-24', '2026-12-27'),
      const TripItem(id: 'night', kind: ItemKind.travel, start: '2026-12-25T02:00', end: '2026-12-25T21:00'),
      visit('palace', '2026-12-25T09:00'),
    ];
    expect(nextItem(items, DateTime.parse('2026-12-24T19:50'))?.id, 'night');
    expect(nextItem(items, DateTime.parse('2026-12-25T22:00'))?.id, 'someday');
  });

  test('tomorrow is a calendar day', () {
    final now = DateTime.parse('2026-12-22T22:00');
    expect(untilText(DateTime.parse('2026-12-24T09:00'), now), 'in 2 days');
    expect(untilText(DateTime.parse('2026-12-23T06:00'), now), 'in 8 h');
    expect(untilText(DateTime.parse('2026-12-23'), now, clock: false), 'tomorrow');
    expect(untilText(DateTime.parse('2026-12-22'), now, clock: false), 'today');
  });

  test('after the trip everything is earlier and open', () {
    final g = at('2027-01-04T09:00');
    expect(g.over, isTrue);
    expect(g.earlier.length, 5);
  });

  test('items without a date stay visible', () {
    for (final now in ['2026-12-19T09:00', '2026-12-23T13:00', '2027-01-04T09:00']) {
      expect(ids(at(now).anyDay), ['someday']);
    }
  });
}
