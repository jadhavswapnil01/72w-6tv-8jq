// lib/features/trips/trip_sections.dart
//
// What the Trip page shows, and in which order: what is on, what is left of today, tonight, what comes, what is behind. Only the plan, the
// clock and, where it is known, what Saarthi saw decide; the page draws it.
import 'package:flutter/foundation.dart';

import '../guide/city_pack.dart' show distanceKm;
import '../me/me_state.dart';
import 'day_groups.dart';
import 'trip_next_up.dart';
import 'trip_plan.dart';
import 'trip_towns.dart';

/// [open]: nothing on it has a day yet.
enum TripStage { open, before, on, over }

/// The day somebody means at [now]: until four in the morning it is still the evening before.
DateTime dayMeant(DateTime now) => now.hour < 4 ? DateTime(now.year, now.month, now.day - 1) : DateTime(now.year, now.month, now.day);

@immutable
class TripSections {
  const TripSections({
    required this.stage,
    required this.day,
    this.first,
    this.last,
    this.now,
    this.seen = false,
    this.next,
    this.today = const [],
    this.behind = const {},
    this.tonight,
    this.needsBed = false,
    this.coming = const [],
    this.earlier = const [],
    this.anyDay = const [],
    this.openDay,
    this.towns = const [],
    this.town,
  });

  final TripStage stage;

  /// The day this is for ([dayMeant]).
  final DateTime day;

  /// The trip's first and last day.
  final DateTime? first, last;

  /// What is on, and what comes after it. [seen]: Saarthi saw them there, it is not only the plan that says so.
  final TripItem? now, next;
  final bool seen;

  /// Everything of today in its order, but for the bed of [tonight]. [behind]: which of it is ticked, skipped or past its time.
  final List<TripItem> today;
  final Set<String> behind;

  /// Where they sleep. [needsBed]: nothing is booked, and they are neither home nor on a night train by then.
  final TripItem? tonight;
  final bool needsBed;
  final List<(DateTime, List<TripItem>)> coming;

  /// The newest day first.
  final List<(DateTime, List<TripItem>)> earlier;
  final List<TripItem> anyDay;

  /// The coming day that stands open without a tap: tomorrow, once today is done or it is evening.
  final DateTime? openDay;

  /// The towns of the trip in their order, and the one of [day].
  final List<TripItem> towns;
  final String? town;

  /// The days to come up to the last one, also those nothing is planned on yet.
  List<(DateTime, List<TripItem>)> get ahead {
    final a = switch (stage) {
      TripStage.before => first,
      TripStage.on => DateTime(day.year, day.month, day.day + 1),
      _ => null,
    };
    if (a == null || last == null || daysBetween(a, last!) > 40) return coming;
    final on = {for (final (d, its) in coming) d: its};
    return [
      for (var i = 0; i <= daysBetween(a, last!); i++)
        if (DateTime(a.year, a.month, a.day + i) case final d) (d, on[d] ?? const []),
    ];
  }

  /// Places of today that were ticked, and how many there are.
  int get done => today.where((i) => i.mark == TripMark.done).length;
  int get places => today.where((i) => i.isSight && i.mark != TripMark.skipped).length;
  int get left => today.where((i) => !behind.contains(i.id)).length;
  int get days => first == null || last == null ? 0 : daysBetween(first!, last!) + 1;

  /// "Day 3 of 5"; null when they are not on the trip.
  int? get dayNumber => stage != TripStage.on || first == null ? null : daysBetween(first!, day) + 1;
}

bool _sleepsThere(TripItem it, DateTime day) {
  if (it.kind != ItemKind.stay || it.status == 'cancelled' || it.mark == TripMark.skipped) return false;
  final a = tripDay(it.start), b = tripDay(it.end);
  return a != null && !a.isAfter(day) && (b == null ? a == day : b.isAfter(day));
}

/// The plan's items as [now] finds them. [me] counts before the clock where it is sure enough.
TripSections sectionsOf(List<TripItem> items, DateTime now, {MeState? me}) {
  final day = dayMeant(now), tomorrow = DateTime(day.year, day.month, day.day + 1);
  final groups = groupDays(TripPlan(items: items).byDay(), day);

  // What leaves in the small hours belongs to the night before.
  bool small(TripItem it) => hasClock(it.start) && tripTime(it.start)!.hour < 4 && tripDay(it.start) == tomorrow;
  final night = [
    for (final (d, its) in groups.coming)
      if (d == tomorrow) ...its.where(small),
  ];
  final coming = [
    for (final (d, its) in groups.coming)
      if (its.where((i) => !night.contains(i)).toList() case final rest when rest.isNotEmpty) (d, rest),
  ];

  // The bed stands at the end of the day, but while they have still to check in at an hour of today.
  final bed = groups.today.where((i) => _sleepsThere(i, day)).lastOrNull;
  final later = bed != null && hasClock(bed.start) && tripTime(bed.start)!.isAfter(now);
  final today = [
    for (final i in groups.today)
      if (later || i.id != bed?.id) i,
    ...night,
  ];
  final behind = {
    for (final i in today)
      if (isOver(i, now)) i.id,
  };
  // A ride they have got off is behind them, whatever its ticket says about the hour.
  if (me != null && me.sure >= 0.6) {
    behind.addAll([
      for (final i in today)
        if (i.kind == ItemKind.travel && hasClock(i.start) && tripTime(i.start)!.isBefore(now) && gotOff(i, me)) i.id,
    ]);
  }
  final left = today.where((i) => !behind.contains(i.id));

  final dated = [
    for (final i in items)
      if (i.status != 'cancelled') ...[?tripDay(i.start), ?tripDay(i.end)],
  ]..sort();
  final first = dated.firstOrNull, last = dated.lastOrNull;
  final home = today.lastOrNull;
  final stage = first == null || last == null
      ? TripStage.open
      : day.isBefore(first)
      ? TripStage.before
      : (day.isAfter(last) || (day == last && left.isEmpty && bed == null && home?.kind == ItemKind.travel))
      ? TripStage.over
      : TripStage.on;
  final onBoard = today.any((i) {
    if (i.kind != ItemKind.travel || i.status == 'cancelled' || i.mark == TripMark.missed) return false;
    final a = tripTime(i.start), b = tripDay(i.end);
    return night.contains(i) || (b != null && b.isAfter(day)) || (b == null && hasClock(i.start) && a!.hour >= 20);
  });

  final known = _seen(items, me);
  // Ticks say more than the clock: a day that runs late is still at what they have yet to see.
  final late = known == null && stage == TripStage.on ? overdue(today, now) : null, next = (late?.minutes ?? 0) >= 30 ? late!.item : null;
  if (next != null)
    behind.removeAll([
      for (final i in today.skip(today.indexOf(next)))
        if (i.mark == null && i.isSight) i.id,
    ]);
  final on =
      known?.now ??
      (known == null
          ? itemOnNow([
              for (final i in items)
                if (next == null || !i.isSight) i,
            ], now)
          : null);
  final evening = now.hour >= 18 || now.hour < 4;
  return TripSections(
    stage: stage,
    day: day,
    first: first,
    last: last,
    now: on,
    seen: known != null,
    next: known?.next ?? next ?? nextItem(items, now, after: on),
    today: today,
    behind: behind,
    tonight: later ? null : bed,
    needsBed: stage == TripStage.on && bed == null && day.isBefore(last!) && !onBoard,
    coming: coming,
    earlier: groups.earlier.reversed.toList(),
    anyDay: groups.anyDay,
    towns: [for (final i in items) if (i.isTown) i],
    town: stage == TripStage.on ? townName(townOn(TripPlan(items: items), day)) : null,
    openDay: switch (stage) {
      TripStage.before => coming.firstOrNull?.$1,
      TripStage.on when evening || left.isEmpty => last!.isBefore(tomorrow) ? null : tomorrow,
      _ => null,
    },
  );
}

/// They are off this ride: seen at or near where it goes, or it was noted.
bool gotOff(TripItem ride, MeState me) {
  if (me.leg?.item == ride.id) return me.leg!.state == 'arrived';
  if (me.today.any((d) => d.item == ride.id && d.state == 'done')) return true;
  final to = ride.to, at = me.position;
  return me.phase != MePhase.journey && to != null && to.placed && at != null && at.sure >= 0.5 && distanceKm(at.lat, at.lng, to.lat!, to.lng!) < 25;
}

/// The place they have yet to get to, and by how many minutes it is late: the first one after what they ticked last, when that tick came
/// only after it should have begun. Whoever has not ticked for hours has stopped doing so: then nobody knows.
({TripItem item, int minutes})? overdue(List<TripItem> today, DateTime now) {
  final last = today.lastIndexWhere((i) => i.mark == TripMark.done), tick = last < 0 ? null : tripTime(today[last].actualEnd);
  if (tick == null || now.hour < 4 || now.difference(tick) > const Duration(hours: 4)) return null;
  final item = today
      .skip(last + 1)
      .where((i) => i.isSight && i.mark == null && i.status != 'cancelled' && hasClock(i.start))
      .firstOrNull;
  if (item == null) return null;
  final due = tripTime(item.start)!;
  return tick.isAfter(due) && now.isAfter(due) ? (item: item, minutes: now.difference(due).inMinutes) : null;
}

/// What Saarthi saw, where it is sure enough to count before the plan's times.
({TripItem? now, TripItem? next})? _seen(List<TripItem> items, MeState? me) {
  if (me == null || me.sure < 0.6 || const {MePhase.none, MePhase.unsure, MePhase.over, MePhase.before}.contains(me.phase)) return null;
  TripItem? find(String? id) => id == null ? null : items.where((i) => i.id == id && i.mark == null).firstOrNull;
  final leg = me.leg, place = me.place;
  final at = place?.since != null && !place!.near ? find(place.item) : null;
  return (
    // At a station they wait or have arrived: the train itself is on only when they ride.
    now: me.phase == MePhase.journey && leg?.state == 'on' ? find(leg!.item) : (at?.kind == ItemKind.travel ? null : at),
    next: switch (find(me.next?.item)) {
      final n? when !n.isTown => n, // a town is where they are, not something to go to next
      _ => null,
    },
  );
}
