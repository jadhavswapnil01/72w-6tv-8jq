// lib/features/trips/trip_towns.dart
//
// Which towns somebody is in on a day of the trip (the server's trips/towns.py says the same). What is booked comes first: a journey puts
// them where it ends until the next one begins. The towns named at sign-up fill what no journey or stay speaks of. Works without internet.
import 'dart:math' as math;

import 'package:intl/intl.dart';

import '../guide/city_pack.dart' show distanceKm;
import 'trip_plan.dart';

const _nearKm = 20.0;

final _hub = RegExp(
  r'\b(junction|jn|railway station|railway|station|stn|terminus|cantt|cantonment|halt|airport|international|domestic|bus stand|bus station|ksr|smvt)\b\.?',
  caseSensitive: false,
);

/// "Hassan Junction" is Hassan.
String stemOf(String name) {
  final s = name.replaceAll(_hub, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  return s.isEmpty ? name.trim() : s;
}

/// The town of a place as one says it: of a station by its own name, when the map knows only the village beside the tracks.
String? townName(TripSpot? s) => s == null ? null : s.city ?? stemOf(s.name);

/// The town of the trip a place is in: by its name, else the nearest.
TripSpot? _townOf(TripSpot s, List<TripItem> towns) {
  final said = {plainName(s.city), plainName(stemOf(s.name)), plainName(s.name)}..remove('');
  for (final t in towns) {
    if (said.contains(plainName(t.place!.name)) || said.contains(plainName(t.place!.city))) return t.place;
  }
  if (!s.placed) return null;
  TripSpot? best;
  var off = _nearKm;
  for (final t in towns) {
    final p = t.place!;
    if (!p.placed) continue;
    final km = distanceKm(s.lat!, s.lng!, p.lat!, p.lng!);
    if (km <= off) (best, off) = (p, km);
  }
  return best;
}

/// When a journey ends; reckoned from the distance when its ticket does not say.
DateTime? arrivalOf(TripItem it) {
  if (hasClock(it.end)) return tripTime(it.end);
  final a = it.from, b = it.to;
  if (!hasClock(it.start) || a == null || b == null || !a.placed || !b.placed) return null;
  final speed = switch (it.mode) {
    TravelMode.flight => 500 * 1.35,
    TravelMode.train => 55,
    TravelMode.auto => 20,
    TravelMode.walk => 4.5,
    TravelMode.metro => 30,
    TravelMode.ferry => 15,
    TravelMode.cab => 32,
    _ => 35,
  };
  return tripTime(it.start)!.add(Duration(minutes: (distanceKm(a.lat!, a.lng!, b.lat!, b.lng!) * 1.35 / speed * 60).round()));
}

bool _on(TripItem i) => i.status != 'cancelled' && i.mark != TripMark.skipped && i.mark != TripMark.missed;

/// They leave from where they came to; else a journey in between is not known yet.
bool _same(TripSpot? a, TripSpot? b) => a == null || b == null || (a.placed && b.placed
    ? distanceKm(a.lat!, a.lng!, b.lat!, b.lng!) <= 40
    : plainName(townName(a)) == plainName(townName(b)));

/// The towns of [day] in their order, and how much of the day between eight and eight they are there.
List<({TripSpot spot, Duration time})> _timesOn(TripPlan plan, DateTime day) {
  final towns = [for (final i in plan.items) if (i.isTown) i];
  final legs = [for (final i in plan.items) if (i.kind == ItemKind.travel && _on(i) && tripTime(i.start) != null) i]
    ..sort((a, b) => tripTime(a.start)!.compareTo(tripTime(b.start)!));
  final a = DateTime(day.year, day.month, day.day, 8), b = DateTime(day.year, day.month, day.day, 20);
  final night = DateTime(day.year, day.month, day.day + 1);
  final out = <({TripSpot spot, Duration time})>[];
  void add(TripSpot? s, DateTime from, DateTime to) {
    if (s == null || !from.isBefore(night) || !to.isAfter(DateTime(day.year, day.month, day.day))) return;
    final t = _townOf(s, towns) ?? (s.city == null ? TripSpot(name: stemOf(s.name), city: stemOf(s.name), lat: s.lat, lng: s.lng) : s);
    final x = from.isAfter(a) ? from : a, y = to.isBefore(b) ? to : b, long = y.isAfter(x) ? y.difference(x) : Duration.zero;
    final at = out.indexWhere((o) => plainName(townName(o.spot)) == plainName(townName(t)));
    at < 0 ? out.add((spot: t, time: long)) : out[at] = (spot: out[at].spot, time: out[at].time + long);
  }

  bool spans(TripItem t) {
    final x = tripDay(t.start), y = tripDay(t.end) ?? x;
    return x != null && !day.isBefore(x) && !day.isAfter(y!);
  }

  // Between the journeys. What no journey tells (a way in between is missing, or nothing comes after), a town they named for that day says.
  for (final (n, i) in legs.indexed) {
    final from = arrivalOf(i) ?? tripTime(i.end) ?? tripTime(i.start)!, next = n + 1 < legs.length ? legs[n + 1] : null;
    // There and back known, the towns in between only by their dates.
    bool between(TripItem t) => tripDay(t.start)!.isAfter(tripDay(wireDay(from))!) && !(tripDay(t.end) ?? tripDay(t.start)!).isAfter(tripDay(next!.start)!);
    final own = i.to == null ? null : _townOf(i.to!, towns);
    final whole = next != null && _same(i.to, next.from) &&
        (daysBetween(from, tripDay(next.start)!) < 2 || !towns.any((t) => !identical(t.place, own) && tripDay(t.start) != null && between(t)));
    if (whole) {
      add(i.to, from, tripTime(next.start)!);
      continue;
    }
    final open = daysBetween(from, day);
    if (open == 0) add(i.to, from, night);
    if (next != null && daysBetween(day, tripTime(next.start)!) == 0) add(next.from, a, tripTime(next.start)!);
    final until = next == null ? null : tripTime(next.start);
    if (open > 0 && !towns.any(spans) && (until == null ? open < 30 : day.isBefore(tripDay(next!.start)!))) add(i.to, a, b);
  }
  if (legs.firstOrNull case final l? when !day.isAfter(tripDay(l.start)!) && towns.any((t) => spans(t) && _townOf(l.from ?? t.place!, [t]) != null)) {
    add(l.from, a, tripTime(l.start)!);
  }
  if (out.isEmpty) {
    for (final i in plan.items) {
      final x = tripDay(i.start), y = tripDay(i.end) ?? x;
      if (i.kind == ItemKind.stay && _on(i) && x != null && !day.isBefore(x) && !day.isAfter(y!)) add(i.place, a, b);
    }
  }
  if (out.isEmpty) {
    for (final t in towns.where(spans)) {
      add(t.place, a, b);
    }
  }
  return out;
}

/// The journey they are still on when [day] begins: a night train, or one at two in the night, which counts with the evening before.
TripItem? awayInto(TripPlan plan, DateTime day) {
  final morning = day.add(const Duration(hours: 5));
  for (final i in plan.items) {
    if (i.kind != ItemKind.travel || !_on(i) || !hasClock(i.start) || !tripTime(i.start)!.isBefore(morning)) continue;
    if (arrivalOf(i)?.isAfter(morning) ?? false) return i;
  }
  return null;
}

/// "until 9:15 pm", and "until about 8 pm" where the ticket does not say when it arrives.
String untilWords(TripItem it, DateTime day) {
  final sure = hasClock(it.end), t = arrivalOf(it)!;
  final at = sure ? t : t.add(Duration(minutes: (t.minute / 30).round() * 30 - t.minute));
  final clock = DateFormat(at.minute == 0 && !sure ? 'h a' : 'h:mm a').format(at).toLowerCase();
  return 'until ${sure ? '' : 'about '}$clock${(at.year == day.year && at.month == day.month && at.day == day.day) ? '' : ', ${dayText(at)}'}';
}

/// The towns of a day in their order: "Mysuru", "Ooty". Through some of them they only pass.
List<TripSpot> townsOn(TripPlan plan, DateTime day) {
  final out = [for (final t in _timesOn(plan, day)) t.spot];
  for (final i in plan.items) {
    if (i.isSight && _on(i) && tripDay(i.start) == day && i.place?.city != null && !out.any((s) => plainName(townName(s)) == plainName(i.place!.city))) {
      if (out.isEmpty) out.add(i.place!);
    }
  }
  return out;
}

/// The town a day is planned in: where they spend most of it, else where they went last.
TripSpot? townOn(TripPlan plan, DateTime day) {
  TripSpot? best;
  var long = const Duration(hours: 1);
  for (final t in _timesOn(plan, day)) {
    if (t.time >= long) (best, long) = (t.spot, t.time);
  }
  if (best != null) return best;
  final towns = townsOn(plan, day);
  if (towns.isNotEmpty) return towns.last;
  final before = [
    for (final i in plan.items)
      if (_on(i) && i.spot != null && !(tripDay(i.end) ?? tripDay(i.start) ?? DateTime(9999)).isAfter(day)) i.spot!,
  ];
  return before.lastOrNull ?? [for (final i in plan.items) if (_on(i)) ?i.spot].firstOrNull;
}

/// "Mysuru to Ooty"; of many "Hassan, Halebidu +2".
String? townsWords(List<TripSpot> towns) {
  final names = [for (final t in towns) ?townName(t)];
  return switch (names.length) {
    0 => null,
    1 => names.single,
    2 => '${names.first} to ${names.last}',
    _ => '${names.first} to ${names.last}, via ${names.length == 3 ? names[1] : '${names.length - 2} towns'}',
  };
}

/// The next day of the trip on which they have some hours in [town]; null when the trip does not go there.
DateTime? dayIn(TripPlan plan, {required String? town, int? cityId, required DateTime from}) => town == null && cityId == null
    ? null
    : _dayWhere(plan, from, (s) => cityId != null && s.cityId == cityId || town != null && plainName(townName(s)) == plainName(town));

/// The same for a place somewhere around a town of the trip.
DateTime? dayAround(TripPlan plan, TripSpot spot, {required DateTime from}) =>
    dayIn(plan, town: townName(spot), cityId: spot.cityId, from: from) ??
    (spot.placed ? _dayWhere(plan, from, (s) => s.placed && distanceKm(s.lat!, s.lng!, spot.lat!, spot.lng!) <= _nearKm * 2) : null);

/// The town they are in on [day] when all of that day is far from [spot], and how far; null when it fits or nothing is known.
({String town, int km})? awayFrom(TripPlan plan, TripSpot spot, DateTime day) {
  if (!spot.placed) return null;
  ({String town, int km})? near;
  for (final t in townsOn(plan, day)) {
    final name = townName(t);
    if (!t.placed || name == null) return null;
    final km = distanceKm(t.lat!, t.lng!, spot.lat!, spot.lng!).round();
    if (km <= 60) return null;
    if (near == null || km < near.km) near = (town: name, km: km);
  }
  return near;
}

DateTime? _dayWhere(TripPlan plan, DateTime from, bool Function(TripSpot town) fits) {
  final days = [
    for (final i in plan.items) ...[?tripDay(i.start), ?tripDay(i.end)],
  ]..sort();
  if (days.isEmpty) return null;
  final first = days.first.isBefore(from) ? from : days.first;
  DateTime? best;
  var long = const Duration(hours: 2);
  for (var n = 0; n <= math.min(daysBetween(first, days.last), 60); n++) {
    final day = DateTime(first.year, first.month, first.day + n);
    for (final t in _timesOn(plan, day)) {
      if (t.time > long && fits(t.spot)) (best, long) = (day, t.time);
    }
  }
  return best;
}
