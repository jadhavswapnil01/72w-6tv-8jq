// lib/features/plans/day_plan.dart
//
// A day as Saarthi planned it (the chat's `day_timeline` card): what the app reads from it, its times after a change, and
// how it goes into the trip. Times follow the server's rules (intel/plans/day.py), so a change shows at once, also without
// internet; the server looks at opening hours and roads right after ([arrangeDay]).
import 'dart:math' as math;

import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;

import '../../core/places/free_picture.dart';
import '../../core/places/place_photos.dart' show PhotoPlace;
import '../ai/assistant/chat_v2_api.dart';
import '../guide/city_pack.dart' show distanceKm;
import '../trips/trip_plan.dart';

typedef DayCard = Map<String, Object?>;

List<Map<String, Object?>> _maps(Object? v) => [
  for (final x in (v as List? ?? const []).whereType<Map>()) x.cast<String, Object?>(),
];

String? _text(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;

LatLng? _point(Object? lat, Object? lng) => lat is num && lng is num ? LatLng(lat.toDouble(), lng.toDouble()) : null;

/// "09:50" as minutes of the day.
int? minutesOf(Object? hm) {
  final m = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch('${hm ?? ''}');
  return m == null ? null : int.parse(m[1]!) * 60 + int.parse(m[2]!);
}

/// Minutes of the day as the server writes them: "09:50".
String hourMinute(int t) => '${(t ~/ 60 % 24).toString().padLeft(2, '0')}:${(t % 60).toString().padLeft(2, '0')}';

/// "9:50 am".
String clockOf(int t) {
  final h = t ~/ 60 % 24, m = (t % 60).toString().padLeft(2, '0');
  return '${h % 12 == 0 ? 12 : h % 12}:$m ${h < 12 ? 'am' : 'pm'}';
}

/// "9:50 – 11:50 am", "11:30 am – 1 pm".
String spanOf(int a, int b) {
  final from = clockOf(a), to = clockOf(b);
  return '${a ~/ 720 == b ~/ 720 ? from.substring(0, from.length - 3) : from} – $to';
}

/// "45 min", "1 h", "1 h 30 min".
String lengthOf(int minutes) {
  final h = minutes ~/ 60, m = minutes % 60;
  return h == 0 ? '$m min' : (m == 0 ? '$h h' : '$h h $m min');
}

/// One step of a day: a place, a meal, or a train to catch.
extension type const DayStep(Map<String, Object?> raw) {
  String get name => _text(raw['name']) ?? 'Place';

  /// What the server calls it, on the card and in the trip.
  String get key => _text(raw['key']) ?? (raw['place_id'] is num ? 'p${raw['place_id']}' : name);

  bool get isMeal => raw['kind'] == 'break';
  bool get leaves => raw['kind'] == 'leave';

  /// Their trip holds it already: it keeps its time.
  bool get fixed => raw['fixed'] == true;

  /// A place this plan proposes.
  bool get isNew => raw['kind'] == null && !fixed;

  LatLng? get at => _point(raw['lat'], raw['lng']);

  /// How Google's photos of it are found.
  PhotoPlace get photos => (googleId: _text(raw['gplace']), name: name, lat: at?.latitude, lng: at?.longitude);
  int get start => minutesOf(raw['start']) ?? 9 * 60;

  /// After midnight the day goes on.
  int get end {
    final e = minutesOf(raw['end']) ?? 0;
    return e > start ? e : (start >= 18 * 60 && e <= 6 * 60 ? e + 24 * 60 : start + 5);
  }

  int get stay => end - start;

  /// When something booked begins, also where they would come late.
  int get booked => minutesOf(raw['at']) ?? start;

  int get travel => (raw['travel_min'] as num?)?.round() ?? 0;
  bool get onFoot => raw['mode'] == 'walk';
  double get km => (raw['km'] as num?)?.toDouble() ?? 0;

  /// Free minutes before it begins.
  int get wait => (raw['wait_min'] as num?)?.round() ?? 0;

  /// When it closes, if they are there in the last two hours before.
  int? get closing => switch (minutesOf(raw['closes'])) {
    final t? when t - end <= 120 => t,
    _ => null,
  };

  String? get ticket => _text(raw['ticket']);
  FreePicture? get picture => FreePicture.from(raw['picture']);
  String? get note => _text(raw['note']);
  String? get warn => _text(raw['warn']);

  /// Why it is in the plan, where something they like is the reason.
  String? get why => _text(raw['why']);
  String? get category => _text(raw['category']);

  /// How long they chose to be there, if they did.
  int? get chosen => (raw['stay'] as num?)?.round();

  /// How long they are there when nothing has to be filled: the day may hold them longer.
  int get usual => chosen ?? (raw['usual'] as num?)?.round() ?? stay;

  /// The same for as long as they choose.
  DayStep lasting(int minutes) => DayStep({
    for (final e in raw.entries)
      if (e.key != 'usual') e.key: e.value,
    'stay': minutes,
    'end': hourMinute(start + minutes),
  });

  /// Where they could eat, for a meal.
  Map<String, Object?>? get eat => (raw['eat'] as Map?)?.cast<String, Object?>();
}

/// One day of a card.
extension type const PlannedDay(Map<String, Object?> raw) {
  DateTime? get date => tripDay(_text(raw['date']));
  List<DayStep> get steps => [
    for (final s in _maps(raw['stops']))
      if (_text(s['name']) != null) DayStep(s),
  ];

  /// The steps with the numbers they carry on the card and on its map: every place has one, meals and trains do not.
  List<(int?, DayStep)> get numbered {
    var n = 0;
    return [for (final s in steps) (s.isMeal || s.leaves ? null : ++n, s)];
  }

  /// Where the day begins: their hotel.
  LatLng? get from => switch (raw['from']) {
    final Map m => _point(m['lat'], m['lng']),
    _ => null,
  };

  /// Places that would fit as well.
  List<DayStep> get more => [for (final s in _maps(raw['more'])) DayStep(s)];

  /// Their own plans it leaves out.
  List<Map<String, Object?>> get instead => _maps(raw['instead']);
  List<Map<String, Object?>> get tips => _maps(raw['tips']);
  Map<String, Object?>? get weather => (raw['weather'] as Map?)?.cast<String, Object?>();

  int get places => steps.where((s) => !s.isMeal && !s.leaves).length;
  int get travel => steps.fold(0, (sum, s) => sum + s.travel);
  double get km => steps.fold(0, (sum, s) => sum + s.km);
  int get tickets => steps.fold(0, (sum, s) => sum + (int.tryParse((s.ticket ?? '').replaceAll(RegExp(r'\D'), '')) ?? 0));

  bool get allPriced => steps.every((s) => s.isMeal || s.leaves || s.ticket != null);

  /// When they set out: from the hotel when it is known, else when the first place begins.
  int get begins {
    final first = steps.firstOrNull;
    return first == null ? 9 * 60 : (first.start - (from == null ? 0 : first.travel)) ~/ 5 * 5;
  }

  PlannedDay withSteps(List<DayStep> steps) => PlannedDay({
    ...raw,
    'stops': [for (final s in steps) s.raw],
  });
}

/// The days of a card; one that holds a single day is that day itself.
List<PlannedDay> daysOf(DayCard card) {
  final days = _maps(card['days']);
  return [
    for (final d in days.length > 1 ? days : [card]) PlannedDay(d),
  ];
}

/// The town of a day: its own in a plan of the whole trip, else that of the card.
({int? id, String? name}) townOfDay(DayCard card, PlannedDay day) {
  final own = day.raw['town'] != null;
  return (id: ((own ? day.raw['town_id'] : card['city_id']) as num?)?.toInt(), name: _text(own ? day.raw['town'] : card['city']));
}

/// The card with [day] in place of its day number [i].
DayCard withDay(DayCard card, int i, PlannedDay day) {
  const whole = {'id', 'type', 'title', 'city', 'city_id', 'credit', 'asked', 'days', 'editable', 'fallback', 'added'};
  final one = {
    for (final e in day.raw.entries)
      if (!whole.contains(e.key)) e.key: e.value,
  };
  final kept = {
    for (final e in card.entries)
      if (whole.contains(e.key)) e.key: e.value,
  };
  final days = _maps(card['days']);
  if (days.length < 2) return {...kept, ...one};
  final all = [for (final (j, d) in days.indexed) j == i ? one : d];
  return {...kept, ...all.first, 'days': all};
}

// ------------------------------------------------------------------------------------------------------------ times

typedef Way = ({int minutes, double km, bool onFoot});

/// The way between two places until the roads are asked: on foot when close, else with the time it takes to find an auto or
/// a place to park.
Way guessWay(LatLng a, LatLng b) {
  final road = distanceKm(a.latitude, a.longitude, b.latitude, b.longitude) * 1.35;
  if (road <= 1.3) return (minutes: math.max(2, (road / 4.5 * 60).round() + 1), km: road, onFoot: true);
  final slow = math.min(road, 8), faster = math.min(math.max(road - 8, 0), 12), far = math.max(road - 20, 0);
  return (minutes: (8 + 60 * (slow / 18 + faster / 30 + far / 42)).round(), km: road, onFoot: false);
}

int _five(num t) => (t / 5).ceil() * 5;

/// How many steps of the day have begun by [now]. They stay as they are, and the day goes on after them.
int begunOf(PlannedDay day, DateTime now) => switch (day.date) {
  null => 0,
  final d => switch (daysBetween(now, d)) {
    0 => day.steps.lastIndexWhere((s) => s.start <= now.hour * 60 + now.minute) + 1,
    < 0 => day.steps.length,
    _ => 0,
  },
};

/// How far today's plan is: [over] steps have ended and [begun] have begun; the one between is where they are now. Nothing
/// of any other day.
({int over, int begun}) progressOf(PlannedDay day, DateTime now) {
  if (day.date == null || daysBetween(now, day.date!) != 0) return (over: 0, begun: 0);
  final begun = begunOf(day, now), there = begun > 0 && day.steps[begun - 1].end > now.hour * 60 + now.minute;
  return (over: there ? begun - 1 : begun, begun: begun);
}

/// When the first step comes that begins or ends after [now], if it is today.
Duration? nextTurn(PlannedDay day, DateTime now) {
  if (day.date == null || daysBetween(now, day.date!) != 0) return null;
  final minute = now.hour * 60 + now.minute;
  final later = [
    for (final s in day.steps) ...[s.start, s.end],
  ].where((t) => t > minute);
  return later.isEmpty ? null : Duration(minutes: later.reduce(math.min) - minute) - Duration(seconds: now.second);
}

/// What a meal is called at that hour, wherever they moved it.
String _mealAt(int t) => t < 11 * 60 ? 'Breakfast' : (t < 16 * 60 ? 'Lunch' : (t < 18 * 60 + 30 ? 'A snack' : 'Dinner'));

/// The day again with its steps in this order: each begins when they can be there, what the trip holds keeps its time, and a
/// dinner that ends the day waits for the evening. Free time becomes a longer stay before it, up to half as long again, but
/// not where they chose how long. Ways the [day] had already stay as they were.
///
/// Today, what has begun by [now] and still comes first stays as it is. The next step keeps its time while it stays the
/// next one; else nobody sets out before now.
PlannedDay inOrder(PlannedDay day, List<DayStep> steps, {int? begins, DateTime? now}) {
  now ??= DateTime.now();
  final known = <String, Way>{}, ate = <String, String>{};
  var last = 'from';
  for (final s in day.steps) {
    if (s.isMeal) ate[s.key] = last;
    if (s.at == null) continue;
    if (s.travel > 0) known['$last>${s.key}'] = known['${s.key}>$last'] = (minutes: s.travel, km: s.km, onFoot: s.onFoot);
    last = s.key;
  }
  var at = day.from;
  last = 'from';
  Way? wayTo(DayStep s) => switch ((at, s.at)) {
    (final a?, final b?) => known['$last>${s.key}'] ?? guessWay(a, b),
    _ => null,
  };
  var begun = begunOf(day, now);
  for (var i = 0; i < begun; i++) {
    if (steps.elementAtOrNull(i)?.key != day.steps[i].key) begun = i;
  }
  for (final s in steps.take(begun)) {
    if (s.at case final spot?) (at, last) = (spot, s.key);
  }
  var t = begun == 0 ? begins ?? day.begins : math.max(begins ?? 0, steps[begun - 1].end);
  if (day.date != null && daysBetween(now, day.date!) == 0 && steps.length > begun) {
    final next = steps[begun], minute = now.hour * 60 + now.minute;
    final onTheWay = next.key == day.steps.elementAtOrNull(begun)?.key && _five(t + (wayTo(next)?.minutes ?? 0)) >= minute;
    if (!onTheWay) t = math.max(t, _five(minute + 15));
  }
  final out = [...steps.take(begun)], waits = [for (var i = 0; i < begun; i++) 0];
  for (final (i, s) in steps.indexed.skip(begun)) {
    final spot = s.at, way = wayTo(s);
    final there = t + (way?.minutes ?? 0);
    var begin = _five(there);
    if (s.fixed) begin = math.max(there, s.booked);
    if (s.key == 'dinner' && i == steps.length - 1) begin = math.max(begin, 19 * 60);
    waits.add(out.isEmpty ? 0 : begin - (i == begun ? out.last.end + (way?.minutes ?? 0) : there));
    final old = {
      'travel_min',
      'mode',
      'km',
      'wait_min',
      'warn',
      'usual',
      'at',
      if (s.isMeal && ate[s.key] != last) ...['eat', 'note'],
    };
    out.add(
      DayStep({
        for (final e in s.raw.entries)
          if (!old.contains(e.key)) e.key: e.value,
        if (s.isMeal) 'name': _mealAt(begin),
        'start': hourMinute(begin),
        'end': hourMinute(begin + s.usual),
        if (way != null && (way.km >= 0.05 || way.minutes > 1)) ...{
          'travel_min': way.minutes,
          'mode': way.onFoot ? 'walk' : 'drive',
          'km': math.max(0.1, (way.km * 10).round() / 10),
        },
        if (s.fixed && there > s.booked) ...{'warn': 'You would arrive late', 'at': hourMinute(s.booked)},
      }),
    );
    t = begin + s.usual;
    if (spot != null) (at, last) = (spot, s.key);
  }
  for (var i = math.max(1, begun); i < out.length; i++) {
    final s = out[i - 1];
    if (i > begun && waits[i] >= 10 && s.isNew && s.chosen == null) {
      final closes = minutesOf(s.raw['closes']) ?? 24 * 60;
      final more = [waits[i], s.stay ~/ 2, closes - s.end].reduce(math.min) ~/ 5 * 5;
      if (more > 0) {
        out[i - 1] = DayStep({...s.raw, 'end': hourMinute(s.end + more), 'usual': s.stay});
        waits[i] -= more;
      }
    }
    if (waits[i] >= 25) out[i] = DayStep({...out[i].raw, 'wait_min': waits[i]});
  }
  return day.withSteps(out);
}

/// The steps with [place] where it means the least detour: before the last meal and before what they have to catch. A meal
/// goes where its time is. Nothing goes before what has begun.
List<DayStep> putIn(PlannedDay day, DayStep place, {DateTime? now}) {
  final steps = day.steps, spot = place.at, begun = begunOf(day, now ?? DateTime.now());
  if (spot == null) {
    final later = steps.indexWhere((s) => s.start >= place.start);
    final i = math.max(begun, later < 0 ? steps.length : later);
    return [...steps.take(i), place, ...steps.skip(i)];
  }
  final end = steps.indexWhere((s) => s.leaves || s.key == 'dinner', begun);
  final last = end < 0 ? steps.length : end;
  double far(LatLng? a, LatLng? b) => a == null || b == null ? 0 : distanceKm(a.latitude, a.longitude, b.latitude, b.longitude);
  var best = last, least = double.infinity;
  for (var i = begun; i <= last; i++) {
    final a = steps.take(i).map((s) => s.at).nonNulls.lastOrNull ?? day.from;
    final b = steps.skip(i).map((s) => s.at).nonNulls.firstOrNull;
    final detour = far(a, spot) + far(spot, b) - far(a, b);
    if (detour <= least) (best, least) = (i, detour);
  }
  return [...steps.take(best), place, ...steps.skip(best)];
}

/// The day worked out by the server: opening hours, roads, how long people usually stay, and what the trip holds. They set
/// out at [begins]. [inOrder]: exactly in this order, else the best one. What has begun today stays as it is, and only the
/// rest is asked for. Null for a day without a date, and when nothing is left of it. [fit]: the day runs late; in this order
/// while everything fits, else without the least important, which the day then names under `left`.
Future<PlannedDay?> arrangeDay(DayCard card, PlannedDay day, {required int begins, required bool inOrder, bool fit = false, DateTime? now}) async {
  final date = day.date;
  if (date == null) return null;
  now ??= DateTime.now();
  final begun = day.steps.take(begunOf(day, now)).toList(), ahead = day.steps.skip(begun.length).toList();
  if (ahead.isEmpty) return day;
  final onTheWay = inOrder && daysBetween(now, date) == 0; // [inOrder] has looked at the clock already
  final trip = card['trip'] == true; // a day of the trip itself: it says all there is, also what is booked
  final from = begun.map((s) => s.at).nonNulls.lastOrNull ?? (trip ? day.from : null);
  final asked = (card['asked'] as Map?)?.cast<String, Object?>() ?? const {};
  final answer = await ChatV2Api.instance.send(
    'POST',
    '/v2/plan/day',
    body: {
      'date': wireDay(date),
      'city_id': ?townOfDay(card, day).id,
      'city': ?townOfDay(card, day).name,
      'start': hourMinute(onTheWay ? ahead.first.start - ahead.first.travel : math.max(begins, begun.lastOrNull?.end ?? 0)),
      'on_time': onTheWay,
      'lat': ?from?.latitude,
      'lng': ?from?.longitude,
      'pace': ?asked['pace'],
      'stops': [
        for (final s in ahead)
          {
            'key': s.key,
            'name': s.name,
            'lat': ?s.at?.latitude,
            'lng': ?s.at?.longitude,
            'stay': ?(trip && s.fixed ? s.usual : s.chosen)?.clamp(10, 600),
            if (trip && s.fixed) 'at': hourMinute(s.booked),
            if (trip && s.raw['own'] == true) 'own': true,
          },
      ],
      'keep_order': inOrder,
      if (trip) ...{'use_trip': false, 'end': ?card['until']},
      if (fit) 'fit': true,
    },
  );
  final made = answer is Map ? answer['card'] : null;
  if (made is! Map) return null;
  var rest = PlannedDay(made.cast<String, Object?>());
  if (trip) rest = _known(rest, ahead);
  if (begun.isEmpty) return rest;
  final had = {for (final s in begun) s.key};
  final steps = [
    for (final s in rest.steps)
      if (!had.contains(s.key)) s,
  ];
  final free = steps.isEmpty ? 0 : steps.first.start - steps.first.travel - begun.last.end;
  if (free >= 25) steps.first = DayStep({...steps.first.raw, 'wait_min': free});
  return PlannedDay({
    for (final e in rest.raw.entries)
      if (e.key != 'from') e.key: e.value,
    'from': ?day.raw['from'],
  }).withSteps([...begun, ...steps]);
}

/// [day] with what the trip knows of its steps and the server does not send back: what is booked, a train to catch.
PlannedDay _known(PlannedDay day, List<DayStep> had) {
  final was = {for (final s in had) s.key: s};
  return day.withSteps([
    for (final s in day.steps)
      if (was[s.key] case final w?)
        DayStep({
          ...s.raw,
          for (final k in const ['kind', 'fixed', 'item', 'own', 'gplace', 'category']) k: ?w.raw[k],
          if (s.raw['place_id'] == null) ...{'icon': ?w.raw['icon'], 'note': ?w.raw['note']},
          if (w.fixed && s.start != w.booked) 'at': hourMinute(w.booked),
        })
      else
        s,
  ]);
}

// --------------------------------------------------------------------------------------------------------- the trip

String _of(DateTime day) => 'day_${wireDay(day)}_';

/// The places of a card as items of the trip, named so that the same plan added twice is there once
/// (the server's day_plan.items_of).
List<TripItem> tripItems(DayCard card) => [
  for (final d in daysOf(card))
    if (d.date case final date?)
      for (final s in d.steps)
        if (s.isNew)
          TripItem(
            id: (_of(date) + s.key).substring(0, math.min(64, (_of(date) + s.key).length)),
            kind: ItemKind.visit,
            place: TripSpot(
              name: s.name,
              city: townOfDay(card, d).name,
              lat: s.at?.latitude,
              lng: s.at?.longitude,
              placeId: (s.raw['place_id'] as num?)?.toInt(),
              cityId: townOfDay(card, d).id,
              gplace: _text(s.raw['gplace']),
              category: s.category,
            ),
            start: wireTime(DateTime(date.year, date.month, date.day, 0, s.start)),
            end: wireTime(DateTime(date.year, date.month, date.day, 0, s.end)),
            source: 'saarthi',
          ),
];

bool _planned(TripItem it, Iterable<PlannedDay> days) => days.any((d) => d.date != null && it.id.startsWith(_of(d.date!)));

bool _sameSight(TripSpot? a, TripSpot? b) {
  if (a == null || b == null) return false;
  if (a.placeId != null && a.placeId == b.placeId) return true;
  if (!a.placed || !b.placed) return false;
  final far = distanceKm(a.lat!, a.lng!, b.lat!, b.lng!);
  if (far > 0.25) return false;
  Set<String> words(String t) => {for (final m in RegExp(r'[\p{L}\p{M}\p{N}]+', unicode: true).allMatches(t.toLowerCase())) m[0]!};
  final p = words(a.name), q = words(b.name);
  return far <= 0.1 || 2 * p.intersection(q).length >= math.max(p.length, q.length);
}

/// What leaves the trip for this plan: what it leaves out; an earlier plan for these days and the days it has moved from, as
/// far as they have not begun (the server's day_plan.into_trip).
Set<String> _leaving(TripPlan trip, DayCard card, DateTime now) {
  final days = daysOf(card), own = {for (final i in tripItems(card)) i.id};
  final moved = card['added'] != null && trip.items.any((it) => own.contains(it.id)); // the old days are gone already
  final gone = {
    ...own,
    for (final d in days)
      for (final x in d.instead) x['item_id'],
  };
  final way = {
    if (!moved)
      for (final d in days) ...?(d.raw['replaces'] as List?),
  };
  final plan = tripItems(card);
  return {
    for (final it in trip.items)
      if (gone.contains(it.id) ||
          // A must-see without a time that this day holds has got its time now.
          it.isSight && !hasClock(it.start) && it.mark == null && plan.any((n) => _sameSight(it.place, n.place)) || (way.contains(it.id) || _planned(it, days)) && (tripTime(it.start)?.isAfter(now) ?? true))
        it.id,
  };
}

/// The trip with this plan in it.
TripPlan intoTrip(TripPlan trip, DayCard card, {DateTime? now}) {
  final gone = _leaving(trip, card, now ?? DateTime.now());
  return trip.withItems([
    for (final it in trip.items)
      if (!gone.contains(it.id)) it,
    ...tripItems(card),
  ]);
}

/// What of their own trip would go, or lies at the same time as a place that is still ahead: then they look at it first.
List<TripItem> touched(TripPlan trip, DayCard card, {DateTime? now}) {
  final days = daysOf(card), at = now ?? DateTime.now();
  final items = tripItems(card).where((i) => tripTime(i.end)!.isAfter(at)).toList();
  final gone = {
    for (final d in days)
      for (final x in d.instead) x['item_id'],
  };
  bool meets(TripItem it) {
    final a = tripTime(it.start), end = tripTime(it.end);
    if (a == null || !hasClock(it.start) || it.kind == ItemKind.stay) return false;
    final b = end != null && hasClock(it.end) && end.isAfter(a) ? end : a.add(const Duration(minutes: 60));
    return items.any((i) => a.isBefore(tripTime(i.end)!) && b.isAfter(tripTime(i.start)!));
  }

  return [
    for (final it in trip.items)
      if (!it.id.startsWith('day_') && (gone.contains(it.id) || meets(it))) it,
  ];
}

/// Whether a plan is in the trip.
enum InTrip {
  /// Nothing planned for these days.
  no,

  /// Another plan is.
  other,

  /// This one is, as it was before it was changed here.
  older,
  yes,
}

/// The places and times of a card, to tell later whether it has changed.
String signature(DayCard card) => [for (final i in tripItems(card)) '${i.id} ${i.start} ${i.end}'].join('|');

InTrip inTrip(TripPlan? trip, DayCard card, {DateTime? now}) {
  final items = tripItems(card), old = trip == null ? const <String>{} : _leaving(trip, card, now ?? DateTime.now());
  final there = {
    for (final it in trip?.items ?? const <TripItem>[])
      if (it.id.startsWith('day_') && old.contains(it.id)) it.id: it,
  };
  if (there.isEmpty || items.isEmpty) return InTrip.no;
  if (items.every((i) => there[i.id]?.start == i.start && there[i.id]?.end == i.end)) return InTrip.yes;
  final added = card['added'], most = items.where((i) => there.containsKey(i.id)).length * 2 > items.length;
  return added == null ? InTrip.other : (added == signature(card) && most ? InTrip.yes : InTrip.older);
}

/// What changed, in words for the next answer.
String changeWords(DayCard card, PlannedDay day) {
  final date = day.date;
  final steps = [for (final s in day.steps) '${hourMinute(s.start)} ${s.name}'].join('; ');
  return 'Changed the day plan "${card['title'] ?? 'Day plan'}"${date == null ? '' : ' (${dayText(date)})'}, now: $steps';
}
