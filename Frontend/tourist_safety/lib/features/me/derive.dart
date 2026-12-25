// lib/features/me/derive.dart
//
// The traveller's state worked out on the phone, from its own positions, the plan, what they said and the clock: for when there is no
// internet. The same as Backend/server/intel/me/state.py, where the reasons for the rules stand: a rule changed there is changed here.
import 'dart:math' as math;

import '../trips/trip_plan.dart';
import 'me_state.dart';
import 'naming.dart';
import 'timeline.dart';

const _soon = Duration(hours: 3), _slow = Duration(minutes: 45), _arriving = Duration(minutes: 45);
const _settled = Duration(minutes: 45), _over = Duration(hours: 12);
const _early = {'flight': 120, 'train': 30, 'bus': 20, 'ferry': 30};
const _speedOf = <String, double>{
  'flight': 500, 'train': 55, 'bus': 35, 'cab': 32, 'own_car': 35, 'own_bike': 32, 'rental': 35, 'auto': 20, 'metro': 30, 'ferry': 15, //
  'walk': 4.5, 'other': 30,
};
const _fastKmh = 25.0, _hillKmh = 18.0, _seen = 0.35;
const _dayFrom = Duration(hours: 4);

/// Something they said or tapped: arrived, left, aboard, missed, done, skipped, later, here, not_here, over, going.
class Word {
  const Word(this.at, this.what, {this.item, this.name, this.lat, this.lng});

  final DateTime at;
  final String what;
  final String? item, name;
  final double? lat, lng;
}

class TownSpot {
  const TownSpot(this.name, this.lat, this.lng);

  final String name;
  final double lat, lng;
}

double _half(double minutes, double half) => math.pow(0.5, math.max(0, minutes) / half).toDouble();

/// What the phone saw, up to [now], and what follows from it.
class Seen {
  Seen(Iterable<Fix> all, Iterable<Motion> felt, this.now)
    : fixes = all.where((f) => !f.at.isAfter(now)).toList()..sort((a, b) => a.at.compareTo(b.at)),
      motions = felt.where((m) => !m.at.isAfter(now)).toList()..sort((a, b) => a.at.compareTo(b.at)) {
    parts = readDay(fixes, motions, now);
  }

  final List<Fix> fixes;
  final List<Motion> motions;
  final DateTime now;
  late final List<Part> parts;

  /// The newest position; an exact one of the last minutes is better than a rough one after it.
  late final Fix? last = () {
    if (fixes.isEmpty) return null;
    final end = fixes.last, exact = fixes.reversed.where((f) => f.acc <= roughM).firstOrNull;
    final better =
        exact != null &&
        end.acc > roughM &&
        end.at.difference(exact.at) <= const Duration(minutes: 20) &&
        metres(end.lat, end.lng, exact.lat, exact.lng) <= end.acc + 500;
    return better ? exact : end;
  }();

  Stay? get stay => switch (parts.lastOrNull) {
    final Stay s when s.open => s,
    _ => null,
  };

  Move? get move => switch (parts.lastOrNull) {
    final Move m => m,
    _ => null,
  };

  String get feels => movingAt(motions, now);

  bool get fast {
    final m = move;
    return (m != null && m.top >= _fastKmh && m.by != 'walk') || (stay == null && feels == 'vehicle');
  }

  double trust(Fix? f) {
    if (f == null) return 0;
    var (start, half) = f.acc <= 50 ? (0.99, 180.0) : (f.acc <= roughM ? (0.9, 120.0) : (0.6, 60.0));
    if (stay == null || feels == 'vehicle' || feels == 'cycle') half = 15;
    return start * _half(minutesOf(now.difference(layUntil(f))), half);
  }

  /// Until when the phone surely lay where [f] saw it.
  DateTime layUntil(Fix f) {
    if (movingAt(motions, f.at) != 'still') return f.at;
    var until = f.at;
    for (final m in motions.where((m) => m.at.isAfter(f.at))) {
      if (m.how != 'still') break;
      until = m.at;
    }
    return until;
  }

  double townTrust(Fix? f) =>
      f == null ? 0 : (f.acc <= roughM ? 0.98 : 0.85) * _half(minutesOf(now.difference(f.at)), fast ? 60 : 720);
}

bool _atNight(DateTime t) => t.hour >= 21 || t.hour < 6;
double _to(Fix f, double lat, double lng) => metres(f.lat, f.lng, lat, lng);
double _toSpot(Fix f, TripSpot p) => metres(f.lat, f.lng, p.lat!, p.lng!);
TripSpot? _placed(TripSpot? p) => p != null && p.placed ? p : null;
String _two(int n) => n.toString().padLeft(2, '0');
String clockOf(DateTime t) => '${_two(t.hour)}:${_two(t.minute)}';
double _round(double v) => (v * 100).round() / 100;
Duration _hoursOf(double h) => Duration(microseconds: (h * Duration.microsecondsPerHour).round());

Duration _lasts(TripItem it) {
  final a = _placed(it.from), b = _placed(it.to), mode = it.mode?.wire;
  if (a != null && b != null) {
    final km = metres(a.lat!, a.lng!, b.lat!, b.lng!) / 1000;
    return _hoursOf(1.25 * km / (_speedOf[mode ?? 'other'] ?? 30) + (mode == 'flight' ? 0.75 : 0.25));
  }
  return Duration(hours: const {'flight': 2, 'train': 8, 'bus': 6}[mode] ?? 2);
}

class _Leg {
  _Leg(this.item, this.start, this.end) : why = [_ticket(item, start, end)];

  final TripItem item;
  final DateTime? start, end;
  String state = 'ahead';
  double sure = 0.9;
  double? part;
  DateTime? since;
  final List<Why> why;
  String? ask;

  /// Arrived, and already somewhere else.
  bool gone = false;

  /// Just arrived there.
  bool fresh(DateTime now) => state == 'arrived' && !gone && since != null && now.difference(since!) <= _arriving;

  void because(String text, DateTime? at, [String by = 'phone']) => why.insert(0, Why(text, at: at, by: by));

  MeLeg out() => MeLeg(
    item: item.id,
    label: item.label,
    mode: item.mode?.wire ?? 'other',
    state: state,
    sure: _round(sure),
    start: start,
    end: end,
    origin: item.from?.name,
    to: item.to?.name,
    part: part == null ? null : _round(part!),
    since: since,
  );

  static Why _ticket(TripItem it, DateTime? a, DateTime? b) {
    final times = a == null ? '' : ' ${clockOf(a)}${b != null && planHasTime(it.end) ? ' to ${clockOf(b)}' : ''}';
    final state = const {'waitlist': ', waitlisted', 'rac': ', RAC'}[it.status] ?? '';
    return Why('${it.locked ? 'Ticket' : 'Your plan'}: ${it.label}$times$state', at: a, by: 'plan');
  }
}

/// Where they are in one journey of the plan; null when it is not its time.
_Leg? _leg(TripItem it, Seen seen, List<Word> words, DateTime now) {
  final a = planHasTime(it.start) ? planTime(it.start) : null, day = planDay(it.start);
  if (day == null) return null;
  final b = planHasTime(it.end) ? planTime(it.end) : a?.add(_lasts(it));
  if (a != null) {
    final end = b!.isAfter(a) ? b : a;
    if (now.isBefore(a.subtract(_soon)) || now.isAfter(end.add(_over))) return null;
  } else {
    final today = dayStart(now);
    if (today != day && today != day.add(const Duration(days: 1))) return null;
  }
  final from = a ?? day, leg = _Leg(it, a, b);

  final said = words.reversed.where((w) => w.item == it.id && const {'arrived', 'aboard', 'missed', 'left'}.contains(w.what)).firstOrNull;
  if (said != null) {
    leg.because(
      switch (said.what) {
        'arrived' => 'You said you arrived',
        'missed' => 'You said you are not on it',
        _ => 'You said you are on it',
      },
      said.at,
      'you',
    );
    if (said.what == 'arrived' || said.what == 'missed') {
      leg
        ..state = said.what
        ..sure = 0.98
        ..since = said.at;
      return leg;
    }
  }

  final o = _placed(it.from), d = _placed(it.to);
  final way = o != null && d != null ? metres(o.lat!, o.lng!, d.lat!, d.lng!) : 100000.0;
  final after = seen.fixes.where((f) => !f.at.isBefore(from.add(const Duration(minutes: 5)))).toList();
  final f = after.lastOrNull;
  if (d != null) {
    final close = math.min(1500.0, math.max(250.0, 0.1 * way));
    var there = after.where((f) => _toSpot(f, d) <= close + math.min(f.acc, close) && (o == null || _toSpot(f, o) > 0.5 * way)).firstOrNull;
    if (there == null && f != null && !seen.fast && _toSpot(f, d) <= math.min(8000, 0.1 * way) + f.acc) there = f;
    if (there != null) {
      leg
        ..state = 'arrived'
        ..sure = 0.95
        ..since = there.at
        ..part = 1
        ..gone = _toSpot(f!, d) > (it.mode == TravelMode.flight ? 12000 : 3000) + f.acc
        ..because('Phone near ${d.name}', there.at);
      return leg;
    }
  }

  if (f != null && o != null) {
    final away = _toSpot(f, o);
    if (away > math.min(5000, math.max(300, 0.1 * way)) + f.acc) {
      if (d != null && away + _toSpot(f, d) <= 1.4 * way + 15000 + f.acc) {
        final late = b != null && now.isAfter(b.add(_slow));
        leg
          ..state = 'on'
          ..part = away / math.max(1, away + _toSpot(f, d))
          ..sure = math.max(0.5, 0.96 * _half(minutesOf(now.difference(f.at)), 480)) * (late ? 0.6 : 1)
          ..because('Phone on the way to ${d.city ?? d.name}', f.at);
        if (late) leg.ask = 'arrived';
        return leg;
      }
      if (a != null && said == null) {
        leg
          ..state = 'unclear'
          ..sure = 0.6
          ..ask = 'aboard'
          ..because('Phone is not on the way of this journey', f.at);
        return leg;
      }
    } else if (a != null && said == null) {
      final late = f.at.difference(a);
      if (late < const Duration(minutes: 20) || (away <= 700 + f.acc && late < const Duration(hours: 3))) {
        leg
          ..state = 'waiting'
          ..sure = 0.7
          ..because('Phone still near ${o.name}', f.at);
      } else {
        leg
          ..state = 'unclear'
          ..sure = math.min(0.9, 0.5 + minutesOf(late) / 360)
          ..ask = it.status == 'waitlist' ? 'ticket' : 'aboard'
          ..because('Phone still in ${o.city ?? o.name} after it left', f.at);
      }
      return leg;
    }
  }

  final last = seen.last;
  if (a == null || now.isBefore(a)) {
    if (a != null && o != null && last != null && seen.trust(last) > 0.3 && a.difference(now) <= _soon) {
      final away = _toSpot(last, o), path = seen.move?.path;
      if (away <= 400 + math.min(last.acc, 600)) {
        leg
          ..state = 'waiting'
          ..sure = 0.95 * seen.trust(last)
          ..since = seen.stay?.start ?? last.at
          ..because('Phone at ${o.name}', last.at);
      } else if (path != null && path.isNotEmpty && _toSpot(path.first, o) > away + 500 && seen.move!.km > 0.8) {
        leg
          ..state = 'heading'
          ..sure = 0.8
          ..because('Moving towards ${o.name}', last.at);
      }
    }
    return a != null || leg.state != 'ahead' ? leg : null;
  }

  // It has left by the clock and nothing was seen since.
  var sure = const {'waitlist': 0.3, 'tentative': 0.4, 'rac': 0.8}[it.status] ?? (it.locked ? 0.8 : 0.55);
  final before = seen.fixes.reversed.where((f) => !f.at.isAfter(a)).firstOrNull;
  if (o != null && before != null && a.difference(before.at) <= const Duration(minutes: 90) && _toSpot(before, o) <= 1000 + before.acc) {
    sure = math.min(0.9, sure + 0.12);
    leg.because('Phone was at ${o.name} before it left', before.at);
  }
  if (said != null) sure = 0.95;
  if (!now.isAfter(b!.add(_slow))) {
    final whole = math.max(1.0, minutesOf(b.difference(a)));
    leg
      ..state = sure >= 0.5 ? 'on' : 'unclear'
      ..sure = now.isAfter(b) ? 0.7 * sure : sure
      ..part = math.min(1, math.max(0, minutesOf(now.difference(a)) / whole));
    if (it.status == 'waitlist' && said == null) leg.ask = 'ticket';
  } else {
    leg
      ..state = sure >= 0.5 ? 'arrived' : 'unclear'
      ..sure = 0.65 * sure
      ..since = b
      ..ask = sure >= 0.5 ? 'arrived' : 'ticket';
  }
  return leg;
}

/// The journey that matters most now.
_Leg? _which(List<_Leg> legs, DateTime now) {
  (int, int) rank(_Leg v) {
    final fresh = v.fresh(now);
    final order = switch (v.state) {
      'on' => 0,
      'waiting' || 'heading' => 1,
      _ when fresh => 2,
      'unclear' => 3,
      'ahead' => 4,
      _ => 5,
    };
    final t = (v.start ?? now).millisecondsSinceEpoch;
    return (order, v.state == 'on' || v.state == 'arrived' ? -t : t);
  }

  _Leg? best;
  for (final v in legs) {
    if (best == null) {
      best = v;
      continue;
    }
    final a = rank(v), b = rank(best);
    if (a.$1 < b.$1 || (a.$1 == b.$1 && a.$2 < b.$2)) best = v;
  }
  return best;
}

typedef _Named = (Stay, Named?);

/// What became of a sight on the plan.
MeDid _did(TripItem it, List<_Named> stays, Seen seen, List<Word> words, DateTime now) {
  const heard = {'done', 'skipped', 'later', 'arrived', 'left'};
  final said = words.reversed.where((w) => w.item == it.id && heard.contains(w.what)).firstOrNull;
  final mine = [
    for (final (s, n) in stays)
      if (n != null && n.spot.item == it.id && n.sure >= sureEnough) (s, n),
  ];
  final s = mine.lastOrNull?.$1, first = mine.firstOrNull?.$1.start;
  if (said != null && const {'done', 'skipped', 'later'}.contains(said.what)) {
    return MeDid(it.id, said.what == 'later' ? 'open' : said.what, start: first, end: s?.end);
  }
  if (s != null) {
    final there = s.open && identical(seen.stay, s);
    return MeDid(it.id, there ? 'now' : 'done', sure: _round(mine.last.$2.sure), start: first, end: there ? null : s.end);
  }
  if (said != null) {
    final there = said.what == 'arrived' && now.difference(said.at) <= const Duration(hours: 2);
    return MeDid(it.id, there ? 'now' : 'done', start: said.at);
  }
  if (it.mark case final mark?) {
    return MeDid(it.id, mark.name, sure: it.by == 'you' ? 0.95 : 0.8, start: it.actualStart == null ? null : planTime(it.actualStart), end: it.actualEnd == null ? null : planTime(it.actualEnd));
  }
  final p = _placed(it.place), a = planHasTime(it.start) ? planTime(it.start) : null;
  if (p != null && a != null) {
    final b = planHasTime(it.end) ? planTime(it.end)! : a.add(const Duration(minutes: 90));
    if (now.isAfter(b.add(const Duration(minutes: 20)))) {
      final around = seen.fixes.where((f) => !f.at.isBefore(a.subtract(const Duration(minutes: 30))) && !f.at.isAfter(b) && f.acc <= 1000).toList();
      final size = placeSize[p.category] ?? 120;
      return around.length >= 2 && around.every((f) => _toSpot(f, p) > size + nearM + f.acc)
          ? MeDid(it.id, 'missed', sure: 0.8)
          : MeDid(it.id, 'unclear', sure: 0.5);
    }
  }
  return MeDid(it.id, 'open');
}

/// What comes next, and when to leave for it.
MeNext? _next(TripPlan plan, List<MeDid> today, List<_Leg> legs, Seen seen, DateTime now, DateTime day) {
  final past = {
    for (final d in today)
      if (d.state != 'open') d.item,
    for (final v in legs)
      if (!const {'ahead', 'heading', 'waiting'}.contains(v.state)) v.item.id,
  };
  (DateTime, int, DateTime)? bestKey;
  (TripItem, DateTime?)? best;
  for (final it in plan.items) {
    final d0 = planDay(it.start);
    if (it.status == 'cancelled' || it.mark != null || past.contains(it.id) || d0 == null || d0.isBefore(day)) continue;
    final t = planHasTime(it.start) ? planTime(it.start) : null;
    if ((t != null && t.isBefore(now.subtract(const Duration(minutes: 20))) && !it.isSight) ||
        (it.kind == ItemKind.stay && t == null && d0 == day)) {
      continue;
    }
    final key = (d0, t != null ? 0 : 1, t ?? DateTime.utc(9999));
    final by = bestKey;
    final sooner = by == null || [key.$1.compareTo(by.$1), key.$2.compareTo(by.$2), key.$3.compareTo(by.$3)].firstWhere((c) => c != 0, orElse: () => 0) < 0;
    if (sooner) {
      bestKey = key;
      best = (it, t);
    }
  }
  if (best == null) return null;
  final (it, t) = best;
  final spot = it.kind == ItemKind.travel ? it.from : it.place, last = seen.last;
  double? km;
  DateTime? leaveBy;
  if (spot != null && spot.placed && last != null && seen.townTrust(last) >= 0.4) {
    final m = _toSpot(last, spot);
    km = (m / 100).round() / 10;
    if (t != null && (dayStart(t) == dayStart(now) || t.difference(now) < const Duration(hours: 12))) {
      leaveBy = t.subtract(wayTime(1.3 * m)).subtract(Duration(minutes: it.kind == ItemKind.travel ? _early[it.mode?.wire] ?? 10 : 0));
    }
  }
  return MeNext(item: it.id, name: spot != null && spot.name.isNotEmpty ? spot.name : it.label, kind: it.kind.name, start: t, leaveBy: leaveBy, km: km);
}

TripItem? _tonight(TripPlan plan, DateTime day) {
  for (final it in plan.items) {
    final d0 = planDay(it.start);
    if (it.kind != ItemKind.stay || it.status == 'cancelled' || d0 == null || d0.isAfter(day)) continue;
    final next = d0.add(const Duration(days: 1)), end = planDay(it.end) ?? d0;
    if (day.isBefore(end.isAfter(next) ? end : next)) return it;
  }
  return null;
}

/// The sight the plan has them at now.
TripItem? _onByPlan(List<TripItem> items, DateTime now) {
  for (final it in items) {
    if (!it.isSight || it.place == null || !planHasTime(it.start)) continue;
    final a = planTime(it.start)!, b = planHasTime(it.end) ? planTime(it.end)! : a.add(const Duration(minutes: 90));
    if (!now.isBefore(a) && !now.isAfter(b)) return it;
  }
  return null;
}

const _months = [
  'January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December', //
];
String _dayName(DateTime t) => '${t.day} ${_months[t.month - 1]}';

/// [known]: places of the guide around their stays; [town]: the town of the newest position; [planTown]: where the plan has them.
MeState derive(TripPlan? plan, Seen seen, List<Word> heard, {List<Spot> known = const [], TownSpot? town, String? planTown}) {
  final now = seen.now;
  final words = heard.where((w) => !w.at.isAfter(now)).toList()..sort((a, b) => a.at.compareTo(b.at));
  final day = dayStart(now.subtract(_dayFrom))!;
  final items = [
    for (final it in plan?.items ?? const <TripItem>[])
      if (it.status != 'cancelled') it,
  ];
  final last = seen.last, stay = seen.stay, trust = seen.trust(last);
  final wrong = {
    for (final w in words)
      if (w.what == 'not_here' && now.difference(w.at) <= const Duration(hours: 12)) w.name,
  };
  final spots = [
    for (final s in [...spotsOf(plan), ...known])
      if (!wrong.contains(s.name)) s,
  ];
  var stays = <_Named>[for (final s in seen.parts.whereType<Stay>()) (s, nameOf(s, spots))];
  var named = stay != null ? stays.lastOrNull?.$2 : null;
  if (stay != null && stay.young && !(named != null && named.spot.item != null && named.sure >= sureEnough)) {
    stays = stays.sublist(0, stays.length - 1);
    named = null;
  }

  var here = town == null || last == null
      ? null
      : Where(town.name, _round(seen.townTrust(last)), lat: town.lat, lng: town.lng, since: _since(seen, town));
  if (planTown != null && planTown.isNotEmpty && (here == null || here.sure < 0.5)) here = Where(planTown, 0.5);

  Where? place;
  final because = <Why>[];
  final told = words.reversed.where((w) => w.what == 'here' && now.difference(w.at) <= const Duration(hours: 2)).firstOrNull;
  final gone = told != null && last != null && last.at.isAfter(told.at) && told.lat != null && _to(last, told.lat!, told.lng!) > 600 + last.acc;
  if (told != null && !gone) {
    place = Where(told.name ?? 'Here', 0.95, lat: told.lat, lng: told.lng, item: told.item, since: told.at);
    because.add(Why('You said so', at: told.at, by: 'you'));
  } else if (named != null && trust >= _seen) {
    var since = stay!.start;
    for (final (s, n) in stays.reversed.skip(1)) {
      if (n == null || n.spot.name != named.spot.name || since.difference(s.end) > again) break;
      since = s.start;
    }
    final s = named.spot;
    place = Where(
      s.name,
      _round(named.sure * trust),
      lat: s.lat,
      lng: s.lng,
      item: s.item,
      kind: s.category.isNotEmpty ? s.category : s.kind,
      since: since,
      near: named.sure < sureEnough,
    );
  }

  final legs = [
    for (final it in items)
      if (it.kind == ItemKind.travel) ?_leg(it, seen, words, now),
  ];
  final leg = _which(legs, now);
  final showLeg = leg != null && (leg.state != 'arrived' || leg.ask != null || leg.fresh(now));
  final today = [
    for (final it in items)
      if (it.isSight && planDay(it.start) == day) _did(it, stays, seen, words, now),
    // Rides they got off, or did not take.
    for (final v in legs)
      if (v.ask == null && (v.state == 'arrived' || v.state == 'missed'))
        MeDid(v.item.id, v.state == 'arrived' ? 'done' : 'missed', sure: v.sure, start: v.start, end: v.since),
  ];
  final sleeps = plan == null ? null : _tonight(plan, day), bed = sleeps?.place;
  final tonight = bed == null ? null : Where(bed.name, sleeps!.locked ? 0.9 : 0.75, lat: bed.lat, lng: bed.lng, item: sleeps.id);
  final next = plan == null ? null : _next(plan, today, legs, seen, now, day);

  final (phase, sure, why, planned) = _phase(items, seen, words, here, place, because.isNotEmpty, tonight, leg, named, trust);
  final asks = _asks(phase, tonight, today, next, legs, items, seen, now, day);
  final m = seen.move;
  return MeState(
    at: now,
    phase: phase,
    sure: _round(math.min(0.99, sure)),
    town: here,
    place: place ?? planned,
    position: last == null ? null : MePosition(last.lat, last.lng, last.acc.roundToDouble(), last.at, _round(trust)),
    movingBy: m == null || !m.open ? null : (const {'walk', 'run', 'cycle'}.contains(seen.feels) ? seen.feels : m.by),
    movingKmh: m == null || !m.open ? null : m.kmh.round(),
    leg: showLeg ? leg.out() : null,
    tonight: tonight,
    next: next,
    today: today,
    because: [...because, ...why].take(4).toList(),
    ask: asks,
    own: true,
  );
}

DateTime? _since(Seen seen, TownSpot town) {
  DateTime? first;
  for (final f in seen.fixes.reversed) {
    if (_to(f, town.lat, town.lng) > 20000 + f.acc) break;
    first = f.at;
  }
  return first;
}

(MePhase, double, List<Why>, Where?) _phase(
  List<TripItem> items,
  Seen seen,
  List<Word> words,
  Where? town,
  Where? place,
  bool told,
  Where? tonight,
  _Leg? leg,
  Named? named,
  double trust,
) {
  final now = seen.now, stay = seen.stay, last = seen.last;
  final starts = [for (final it in items) ?planTime(it.start, 0)];
  final ends = [for (final it in items) ?(planTime(it.end, 23) ?? planTime(it.start, 23))];
  DateTime least(List<DateTime> v) => v.reduce((a, b) => b.isBefore(a) ? b : a);
  DateTime most(List<DateTime> v) => v.reduce((a, b) => b.isAfter(a) ? b : a);
  final over = words.reversed.where((w) => w.what == 'over' || w.what == 'going').firstOrNull;

  // A journey comes first: whoever is on a train is on a train, whatever the day's plan says.
  if (leg != null && leg.sure >= 0.5) {
    if (leg.state == 'on') return (MePhase.journey, leg.sure, leg.why, null);
    if (leg.state == 'waiting') return (MePhase.waiting, leg.sure, leg.why, null);
    if (leg.state == 'heading') return (MePhase.toStation, leg.sure, leg.why, null);
  }
  if (leg != null && leg.state == 'arrived' && leg.since != null) {
    final ago = now.difference(leg.since!);
    if ((leg.fresh(now) && !(stay != null && named != null && named.spot.kind != 'station')) || (leg.ask != null && trust < _seen && ago <= _soon)) {
      return (MePhase.arriving, leg.sure, leg.why, null);
    }
  }

  if (over != null && over.what == 'over' && !starts.any((t) => t.isAfter(over.at) && !t.isAfter(now.add(_soon)))) {
    return (MePhase.over, 0.97, [Why('You said the trip is over', at: over.at, by: 'you')], null);
  }
  if (starts.isNotEmpty) {
    final first = least(starts);
    if (now.isBefore(first.subtract(_soon))) return (MePhase.before, 0.95, [Why('Your trip begins on ${_dayName(first)}', at: first, by: 'plan')], null);
  }
  if (ends.isNotEmpty) {
    final end = most(ends);
    if (now.isAfter(end.add(_over))) return (MePhase.over, 0.9, [Why('Your plan ended on ${_dayName(end)}', at: end, by: 'plan')], null);
    final first = items.where((it) => it.kind == ItemKind.travel && _placed(it.from) != null).firstOrNull;
    final home = first?.from;
    if (home != null &&
        (planTime(first!.start) ?? now).isBefore(now.subtract(const Duration(hours: 6))) &&
        last != null &&
        seen.townTrust(last) > 0.4 &&
        _toSpot(last, home) <= 15000 + math.min(last.acc, 5000) &&
        !most(starts).isAfter(now)) {
      return (MePhase.over, 0.85, [Why('Back in ${home.city ?? home.name}', at: last.at)], null);
    }
  }

  final settled = stay != null && now.difference(stay.start) >= _settled && const {'still', '', 'walk'}.contains(seen.feels);
  if (place != null && (trust >= _seen || told)) {
    final why = [
      if (!told)
        place.since != null
            ? Why('Phone ${place.near ? 'near' : 'at'} ${place.name} since ${clockOf(place.since!)}', at: last?.at)
            : Why('Phone near ${place.name}', at: last?.at),
      if (place.item != null) const Why('It is on your plan', by: 'plan'),
    ];
    final sleeping = named == null || named.spot.kind == 'stay' || named.sure < sureEnough;
    if (_atNight(now) && settled && sleeping) return (MePhase.night, math.max(place.sure, 0.6 * trust), why, null);
    if (!place.near) return (MePhase.place, place.sure, why, null);
  }
  if (stay != null && _atNight(now) && settled && trust >= _seen) {
    return (MePhase.night, 0.75 * trust, [Why('Phone still at one spot since ${clockOf(stay.start)}', at: stay.end)], null);
  }
  final m = seen.move;
  if (m != null && m.open && (m.by == 'road' || m.by == 'air') && trust >= 0.3 && m.km >= 10 && m.top >= _hillKmh) {
    return (MePhase.journey, 0.8 * math.max(trust, 0.6), [Why('Moving at about ${m.kmh.round()} km/h', at: m.end)], null);
  }
  if (last != null && seen.townTrust(last) >= 0.5 && (trust >= _seen || _onByPlan(items, now) == null)) {
    final where = town != null && town.sure >= 0.5 ? town.name : null;
    return (
      items.isEmpty ? MePhase.none : MePhase.town,
      seen.townTrust(last),
      [Why(where != null ? 'Phone in $where' : 'Your last position', at: last.at)],
      null,
    );
  }

  // Nothing seen lately: what the plan and the clock say, marked as no more than that.
  if (items.isEmpty) return (MePhase.none, 0.5, const [], null);
  final on = _onByPlan(items, now), p = on?.place;
  if (p != null) {
    return (
      MePhase.place,
      0.45,
      [Why('Your plan has you at ${p.name}', at: planTime(on!.start), by: 'plan')],
      Where(p.name, 0.45, lat: p.lat, lng: p.lng, item: on.id),
    );
  }
  if (tonight != null && (now.hour >= 22 || now.hour < 6)) {
    return (MePhase.night, 0.55, [Why('You planned to sleep at ${tonight.name}', by: 'plan')], null);
  }
  const only = [Why('Only your plan says so: no position for a while', by: 'plan')];
  return town != null ? (MePhase.town, 0.4, only, null) : (MePhase.unsure, 0.2, only, null);
}

/// What is worth asking, the most useful first.
List<MeAsk> _asks(MePhase phase, Where? tonight, List<MeDid> today, MeNext? next, List<_Leg> legs, List<TripItem> items, Seen seen, DateTime now, DateTime day) {
  final asks = [
    for (final v in legs)
      if (v.ask != null) MeAsk(v.ask!, v.item.id),
  ];
  final begun = items.any((it) => !(planTime(it.start, 0) ?? DateTime.utc(9999)).isAfter(now));
  if (const {MePhase.over, MePhase.before, MePhase.none}.contains(phase) || !begun) return asks;
  final travels = legs.any((v) => const {'on', 'ahead', 'waiting', 'heading'}.contains(v.state) && v.end != null && dayStart(v.end)!.isAfter(day));
  if (tonight == null && !travels && now.hour >= 13) {
    final settled = seen.stay != null && now.difference(seen.stay!.start) >= _settled;
    asks.add(MeAsk(settled && now.hour * 60 + now.minute >= 21 * 60 + 30 ? 'sleeps_here' : 'stay'));
  }
  for (final d in today) {
    if (d.state == 'unclear') asks.add(MeAsk('went', d.item));
  }
  if (next == null && legs.isEmpty && now.hour >= 18) asks.add(const MeAsk('over'));
  return asks.take(6).toList();
}
