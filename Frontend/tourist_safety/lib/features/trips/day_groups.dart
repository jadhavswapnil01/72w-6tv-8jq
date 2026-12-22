import 'package:material_ui/material_ui.dart';

import 'trip_plan.dart';

/// The days of a trip the way somebody in the middle of it reads them: today, then what comes, then what is over.
@immutable
class DayGroups {
  const DayGroups({
    this.today = const [],
    this.coming = const [],
    this.earlier = const [],
    this.anyDay = const [],
    this.freeDay = false,
  });

  /// Everything of today, and what began earlier and is still going on (an overnight train, the hotel).
  final List<TripItem> today;
  final List<(DateTime, List<TripItem>)> coming;
  final List<(DateTime, List<TripItem>)> earlier;

  /// Things without a date.
  final List<TripItem> anyDay;

  /// Nothing is planned for today, though the trip goes on. The plan holds one trip after another, so days that
  /// lie more than two empty days apart belong to different trips, and between trips no day is "free".
  final bool freeDay;

  /// The traveller is on the trip.
  bool get underWay => today.isNotEmpty || freeDay;

  /// Nothing is left: the days behind are the page.
  bool get over => earlier.isNotEmpty && today.isEmpty && coming.isEmpty;
}

DayGroups groupDays(List<(DateTime?, List<TripItem>)> days, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final before = <TripItem>[], on = <TripItem>[], tonight = <TripItem>[], anyDay = <TripItem>[];
  final coming = <DateTime, List<TripItem>>{}, earlier = <DateTime, List<TripItem>>{};
  DateTime? last;
  for (final (day, items) in days) {
    if (day == null) {
      anyDay.addAll(items);
    } else if (day == today) {
      on.addAll(items);
    } else if (day.isAfter(today)) {
      (coming[day] ??= []).addAll(items);
    } else {
      for (final it in items) {
        final end = tripDay(it.end);
        if (end == null || end.isBefore(today)) {
          (earlier[day] ??= []).add(it);
          final until = end ?? day;
          if (last == null || until.isAfter(last)) last = until;
        } else if (it.kind == ItemKind.stay && end.isAfter(today)) {
          tonight.add(it); // the day ends there
        } else {
          before.add(it);
        }
      }
    }
  }
  final todays = [...before, ...on, ...tonight];
  final next = coming.keys.fold<DateTime?>(null, (a, b) => a == null || b.isBefore(a) ? b : a);
  List<(DateTime, List<TripItem>)> inOrder(Map<DateTime, List<TripItem>> m) =>
      [for (final d in m.keys.toList()..sort()) (d, m[d]!)];
  return DayGroups(
    today: todays,
    coming: inOrder(coming),
    earlier: inOrder(earlier),
    anyDay: anyDay,
    freeDay: todays.isEmpty && last != null && next != null && daysBetween(last, next) <= 3,
  );
}
