// lib/features/trips/trip_day.dart
//
// A day of the trip as the day editor and the planner know it (features/plans/day_plan.dart), and back again; and where on another day
// something finds its time. Works without internet: opening hours and roads are looked at by the server afterwards.
import 'dart:math' as math;

import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;

import '../guide/city_pack.dart' show distanceKm;
import '../plans/day_plan.dart';
import 'trip_next_up.dart';
import 'trip_plan.dart';
import 'trip_sections.dart';

/// So long before it leaves they are there (the server's trips/advice.py EARLY_MIN).
int _early(TravelMode? m) => switch (m) {
  TravelMode.flight => 90,
  TravelMode.train => 25,
  TravelMode.bus => 15,
  _ => 10,
};

/// Booked: it keeps its time.
bool keepsTime(TripItem it) => it.kind != ItemKind.visit || it.locked || it.ref != null;

LatLng? _at(TripSpot? s) => s != null && s.placed ? LatLng(s.lat!, s.lng!) : null;

int _minute(DateTime t) => t.hour * 60 + t.minute;

/// The end of a day that is not planned to go on longer (the server's plans/draft.py WHOLE).
const _evening = 20 * 60 + 30;

/// The places of one day of the trip as a card of the planner.
class TripDay {
  TripDay._(this.date, this.card, this._ids);

  final DateTime date;
  final DayCard card;

  /// Which item of the trip a step is.
  final Map<String, TripItem> _ids;

  PlannedDay get day => PlannedDay(card);
  TripItem? itemOf(DayStep s) => _ids[s.key];

  /// How many of its places can be moved.
  int get free => day.steps.where((s) => !s.fixed).length;

  /// The places of [day] that are still ahead at [now], or null when there are none. [on]: where they are now; [without]: what is seen
  /// already, or not to be planned; [here]: where today goes on from; [anew]: with new times from now on, also when nothing is late. Between two journeys only one part of a day can be arranged: today
  /// the one they are in, else the one with the most places.
  static TripDay? of(TripPlan plan, DateTime day, DateTime now, {TripItem? on, Set<String> without = const {}, LatLng? here, bool anew = false}) {
    final today = day == dayMeant(now) && now.hour >= 4, minute = _minute(now);
    final items = [
      for (final (d, its) in plan.byDay())
        for (final i in its)
          if (i.status != 'cancelled' &&
              i.mark == null &&
              !without.contains(i.id) &&
              !(today && i.kind == ItemKind.visit && keepsTime(i) && isOver(i, now)))
            if (d == day || (i.kind == ItemKind.travel && tripDay(i.end) == day)) i,
    ];
    var parts = <({TripItem? arrive, List<TripItem> places, TripItem? leave})>[];
    TripItem? arrive;
    var places = <TripItem>[];
    for (final i in items) {
      if (i.kind == ItemKind.travel) {
        parts.add((arrive: arrive, places: places, leave: tripDay(i.start) == day && hasClock(i.start) ? i : null));
        (arrive, places) = (i, <TripItem>[]);
      } else if (i.kind == ItemKind.visit && _at(i.place) != null && (tripDay(i.end) ?? day) == day) {
        places.add(i);
      }
    }
    parts.add((arrive: arrive, places: places, leave: null));
    if (today) parts = parts.where((p) => p.leave == null || tripTime(p.leave!.start)!.isAfter(now)).toList();
    parts = parts.where((p) => p.places.isNotEmpty).toList();
    if (parts.isEmpty) return null;
    final part = today ? parts.first : parts.reduce((a, b) => b.places.length > a.places.length ? b : a);

    final ids = <String, TripItem>{}, steps = <DayStep>[];
    var timed = true;
    void add(TripItem it, String key, Map<String, Object?> raw) {
      final k = ids.containsKey(key) ? 'n:${it.id}' : key;
      ids[k] = it;
      steps.add(DayStep({'key': k, 'name': it.label, 'item': it.id, ...raw}));
    }

    for (final it in part.places) {
      final p = it.place!, begins = hasClock(it.start) ? _minute(tripTime(it.start)!) : null;
      final ends = begins != null && hasClock(it.end) ? _minute(tripTime(it.end)!) : null;
      final stay = ends != null && ends > begins! ? ends - begins : null;
      final start = begins ?? (steps.lastOrNull?.end ?? 9 * 60 + 15) + 15;
      timed = timed && begins != null;
      add(it, p.placeId == null ? 'n:${it.id}' : 'p${p.placeId}', {
        'lat': p.lat,
        'lng': p.lng,
        'start': hourMinute(math.min(start, 23 * 60)),
        'end': hourMinute(math.min(start, 23 * 60) + (stay ?? 60)),
        'stay': ?stay?.clamp(10, 600),
        'place_id': ?p.placeId,
        'gplace': ?p.gplace,
        'category': ?p.category,
        'icon': ?p.category,
        if (keepsTime(it) && begins != null) 'fixed': true,
        if (it.source != 'saarthi') 'own': true,
      });
    }
    if (part.leave case final leave?) {
      final from = _at(leave.from), t = _minute(tripTime(leave.start)!), early = _early(leave.mode);
      add(leave, 'n:${leave.id}', {
        'name': leave.from?.name ?? leave.label,
        'kind': 'leave',
        'fixed': true,
        'icon': leave.mode?.name,
        'lat': ?from?.latitude,
        'lng': ?from?.longitude,
        'start': hourMinute(math.max(0, t - early)),
        'end': hourMinute(t),
        'note': '${leave.label} at ${clockOf(t)}',
      });
    }

    final there = part.arrive == null ? null : tripTime(part.arrive!.end);
    final arrived = there != null && hasClock(part.arrive!.end) && tripDay(part.arrive!.end) == day ? _minute(there) + 30 : null;
    final bed = plan.items.where((i) {
      final a = tripDay(i.start), b = tripDay(i.end);
      return i.kind == ItemKind.stay && i.status != 'cancelled' && a != null && a.isBefore(day) && (b == null || !b.isBefore(day));
    }).lastOrNull;
    final p0 = part.places.first.place!;
    if (here != null && distanceKm(here.latitude, here.longitude, p0.lat!, p0.lng!) > 45) here = null; // not on the trip: no way from there
    final from =
        (today ? here : null) ??
        _at(part.arrive?.to) ??
        _at(bed?.place) ??
        (today ? null : _at(items.where((i) => i.kind == ItemKind.stay).firstOrNull?.place));
    final nowThere = on == null ? null : ids.entries.where((e) => e.value.id == on.id).firstOrNull?.key;
    final late = today && (anew || steps.any((s) => s.start <= minute && s.key != nowThere));
    // A day that runs late may end half an hour later than it was meant to.
    final last = steps.lastWhere((s) => !s.leaves, orElse: () => steps.last).end + (late ? 30 : 0);
    final city = part.places.map((i) => i.place!).where((p) => p.city != null || p.cityId != null).firstOrNull;
    final raw = <String, Object?>{
      'type': 'day_timeline',
      'title': dayText(day),
      'trip': true,
      'date': wireDay(day),
      'city': ?city?.city,
      'city_id': ?city?.cityId,
      'until': part.leave == null ? hourMinute(math.min(math.max(last, _evening), 23 * 60 + 55)) : hourMinute(_minute(tripTime(part.leave!.start)!)),
      if (from != null) 'from': {'lat': from.latitude, 'lng': from.longitude},
      'stops': [for (final s in steps) s.raw],
    };

    // Where the clock has gone past what they have still ahead, and where nothing has a time yet, the day gets its times now.
    if (!late && timed) return TripDay._(day, raw, ids);
    final first = steps.where((s) => s.key == nowThere).toList(), rest = steps.where((s) => s.key != nowThere).toList();
    final begins = today ? _fives(minute + 15) : math.max(arrived ?? 0, 9 * 60 + 30);
    // The order says enough: every step gets its time from the one before it.
    var t = begins;
    final fresh = PlannedDay(raw).withSteps([
      for (final s in first) DayStep({...s.raw, 'end': hourMinute(math.max(s.end, minute + 5))}),
      for (final s in rest)
        if (s.fixed)
          s
        else
          DayStep({...s.raw, 'start': hourMinute(math.min(t++, 23 * 60 + 50)), 'end': hourMinute(math.min(t + s.stay, 23 * 60 + 58))}),
    ]);
    final made = inOrder(fresh, [for (final s in fresh.steps) _lasting(s, steps)], begins: begins, now: now);
    return TripDay._(day, _inDay(made).raw, ids);
  }

  /// [s] for as long as it was planned.
  static DayStep _lasting(DayStep s, List<DayStep> as) {
    final was = as.firstWhere((x) => x.key == s.key);
    return s.fixed || s.start == was.start
        ? s
        : DayStep({...s.raw, 'end': hourMinute(math.min(s.start + was.stay, 23 * 60 + 59)), 'usual': was.stay});
  }

  static int _fives(int t) => (t / 5).ceil() * 5;

  /// The trip with the times of [made]. What it no longer has goes to the day in [put] (null: any day), or leaves the trip when it is in
  /// [gone]. What is booked stays as it is.
  TripPlan into(TripPlan plan, PlannedDay made, {Map<String, DateTime?> put = const {}, Set<String> gone = const {}}) {
    final steps = {for (final s in made.steps) _ids[s.key]?.id: s}, mine = {for (final i in _ids.values) i.id};
    String at(int minute) => wireTime(DateTime(date.year, date.month, date.day, 0, minute));
    var out = plan.withItems([
      for (final i in plan.items)
        if (!mine.contains(i.id) || keepsTime(i))
          i
        else if (steps[i.id] case final s?)
          i.copyWith(start: at(s.start), end: hasClock(i.end) || s.chosen != null ? at(s.end) : null, clearEnd: !hasClock(i.end) && s.chosen == null)
        else if (!gone.contains(i.id))
          i.copyWith(clearStart: true, clearEnd: true),
    ]);
    for (final MapEntry(key: id, value: day) in put.entries) {
      final it = plan.items.where((i) => i.id == id).firstOrNull;
      if (day != null && it != null && !steps.containsKey(id)) out = movedTo(out, it, day, DateTime.now());
    }
    return out;
  }
}

/// Nothing is planned past midnight: what would begin after it stands at the edge of the day, marked, until something makes way.
PlannedDay _inDay(PlannedDay day) {
  final out = <DayStep>[];
  var over = false, last = 0;
  for (final s in day.steps) {
    over = over || s.start < last;
    last = s.start;
    out.add(
      DayStep({
        for (final e in s.raw.entries)
          if (e.key != 'over') e.key: e.value,
        if (over) ...{'start': '23:50', 'end': '23:59', 'usual': s.usual, 'over': true},
      }),
    );
  }
  return day.withSteps(out);
}

/// [day] without what no longer fits before [end], for when the server cannot be asked: the last of Saarthi's own ideas goes first, then
/// the last of theirs. What is booked stays.
({PlannedDay day, List<DayStep> left}) fitHere(PlannedDay day, int end, DateTime now) {
  final left = <DayStep>[];
  for (;;) {
    final steps = day.steps, begun = begunOf(day, now);
    bool bad(DayStep s) => s.leaves || s.fixed ? s.warn != null : s.raw['over'] == true || s.end > end;
    // Only what lies before the trouble can end it.
    final open = [
      for (final (i, s) in steps.indexed)
        if (bad(s))
          [
            for (final x in steps.take(i + 1).skip(begun))
              if (!x.fixed) x,
          ],
    ].where((l) => l.isNotEmpty).firstOrNull;
    if (open == null) return (day: day, left: left);
    final out = open.lastWhere((s) => s.raw['own'] != true, orElse: () => open.last);
    left.insert(0, out);
    day = _inDay(
      inOrder(
        day,
        [
          for (final s in steps)
            if (s.key != out.key) s,
        ],
        begins: begun == 0 ? open.first.start - (day.from == null ? 0 : open.first.travel) : null,
        now: now,
      ),
    );
  }
}

// ------------------------------------------------------------------------------------------------------- another day

/// How long [it] takes: as it is planned, else an hour.
int _length(TripItem it) {
  final a = tripTime(it.start), b = tripTime(it.end);
  return a != null && b != null && hasClock(it.start) && hasClock(it.end) && b.isAfter(a) ? math.min(b.difference(a).inMinutes, 12 * 60) : 60;
}

/// Where [it] finds its time on [day]: at its own hour when that is free, else the nearest free one. Null: it had no hour, or the day is full.
int? timeOn(TripPlan plan, TripItem it, DateTime day, DateTime now) {
  if (!hasClock(it.start)) return null;
  const margin = 15;
  final long = _length(it), want = _minute(tripTime(it.start)!);
  final busy = <(int, int)>[
    for (final i in plan.items)
      if (i.id != it.id && i.status != 'cancelled' && i.mark == null && i.kind != ItemKind.stay)
        if (i.kind == ItemKind.travel) ...[
          if (tripDay(i.start) == day && hasClock(i.start))
            (_minute(tripTime(i.start)!) - _early(i.mode), tripDay(i.end) == day && hasClock(i.end) ? _minute(tripTime(i.end)!) + 30 : 24 * 60)
          else if (tripDay(i.end) == day && hasClock(i.end))
            (0, _minute(tripTime(i.end)!) + 30),
        ] else if (tripDay(i.start) == day && hasClock(i.start))
          (_minute(tripTime(i.start)!), _minute(tripTime(i.start)!) + _length(i)),
  ];
  final from = daysBetween(now, day) == 0 ? TripDay._fives(_minute(now) + 15) : 8 * 60;
  bool fits(int t) => t >= from && t + long <= 22 * 60 && busy.every((b) => t + long + margin <= b.$1 || t >= b.$2 + margin);
  if (want + long > 22 * 60 && want >= from && busy.every((b) => want + long + margin <= b.$1 || want >= b.$2 + margin)) return want; // a night out
  for (var away = 0; away <= 14 * 60; away += 15) {
    if (fits(want - away)) return want - away;
    if (fits(want + away)) return want + away;
  }
  return null;
}

/// The trip with [it] on [day], at the time it finds there; null: any day.
TripPlan movedTo(TripPlan plan, TripItem it, DateTime? day, DateTime now) {
  final t = day == null ? null : timeOn(plan, it, day, now), long = _length(it);
  final to = day == null
      ? it.copyWith(clearStart: true, clearEnd: true)
      : t == null
      ? it.copyWith(start: wireDay(day), clearEnd: true)
      : it.copyWith(
          start: wireTime(DateTime(day.year, day.month, day.day, 0, t)),
          end: hasClock(it.end) ? wireTime(DateTime(day.year, day.month, day.day, 0, t + long)) : null,
          clearEnd: !hasClock(it.end),
        );
  final others = [
    for (final i in plan.items)
      if (i.id != it.id) i,
  ];
  return plan.withItems([...others, to]);
}

// ------------------------------------------------------------------------------------------------------------- late

/// By how many minutes today runs behind its plan; 0 when nobody can say. Only what is known counts: a place that was ticked after the
/// next should have begun, or that Saarthi still sees them at.
int behindBy(TripSections s, DateTime now) {
  if (s.stage != TripStage.on || now.hour < 4) return 0;
  if (!s.seen) return overdue(s.today, now)?.minutes ?? 0;
  final at = s.now;
  if (at?.kind != ItemKind.visit) return 0;
  final next = s.today.where((i) => i.kind == ItemKind.visit && i.mark == null && i.id != at!.id && hasClock(i.start));
  final due = next.map((i) => tripTime(i.start)!).where((t) => t.isAfter(tripTime(at!.start) ?? now)).firstOrNull;
  return due == null ? 0 : math.max(0, now.difference(due).inMinutes);
}

/// Those of today whose time went by without a tick. Whoever ticks their places has not seen them yet; else nobody knows.
({List<TripItem> passed, bool ahead}) unticked(TripSections s, DateTime now) => (
  passed: [
    for (final i in s.today)
      if (i.kind == ItemKind.visit && i.mark == null && i.id != s.now?.id && !keepsTime(i) && isOver(i, now) && _at(i.place) != null) i,
  ],
  ahead: s.seen || s.today.any((i) => i.mark == TripMark.done),
);

/// The town they are in on [day]: where something is planned, else where they sleep, else where they went last.
TripSpot? townOn(TripPlan plan, DateTime day) {
  TripSpot? town(TripSpot? s) => s == null || s.city == null && s.cityId == null ? null : s;
  final live = [
    for (final i in plan.items)
      if (i.status != 'cancelled') i,
  ];
  bool before(TripItem i) => !(tripDay(i.end) ?? tripDay(i.start) ?? DateTime(9999)).isAfter(day);
  for (final i in live) {
    if (i.kind == ItemKind.visit && tripDay(i.start) == day) {
      if (town(i.place) case final t?) return t;
    }
  }
  for (final i in live) {
    final a = tripDay(i.start), b = tripDay(i.end);
    if (i.kind == ItemKind.stay && a != null && !a.isAfter(day) && (b == null ? a == day : !b.isBefore(day))) {
      if (town(i.place) case final t?) return t;
    }
  }
  return [
        for (final i in live)
          if (before(i)) ?town(i.spot),
      ].lastOrNull ??
      [for (final i in live) ?town(i.spot)].firstOrNull;
}
