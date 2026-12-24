// lib/features/map/trip_map_model.dart
//
// What the map draws of a trip: the ways between its places, how each is travelled, and which of them matter at the zoom
// and on the day somebody looks at. From far away one line leads from town to town; close by every road is there, once,
// however often it is taken.
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;

import '../../core/location/geo.dart';
import '../trips/trip_next_up.dart' show isOver;
import '../trips/trip_plan.dart';
import 'trip_roads.dart';

/// How far along the trip a way is.
enum LegWhen { done, today, coming }

/// How much of the trip the map shows at once.
enum MapLevel {
  trip,
  town,
  street;

  static MapLevel of(double zoom) => zoom < 9 ? trip : (zoom <= 13 ? town : street);
}

enum WayKind { road, walk, rail, metro, air, water }

/// One way of the trip, from place to place.
@immutable
class TripWay {
  const TripWay({required this.a, required this.b, required this.kind, required this.when, this.day, this.until, this.journey});

  final LatLng a, b;
  final WayKind kind;
  final LegWhen when;

  /// The day it is travelled, and the last one when that is another.
  final DateTime? day, until;

  /// The train, the flight, the bus this is; null for the way between two places of a day.
  final TripItem? journey;

  bool on(DateTime d) => day != null && !d.isBefore(day!) && !d.isAfter(until ?? day!);

  double get metres => distanceM(a.latitude, a.longitude, b.latitude, b.longitude);

  /// What to ask the server for; null for what leads over no road.
  RoadAsk? get ask => switch (kind) {
    WayKind.air || WayKind.water => null,
    WayKind.rail => (a: a, b: b, mode: 'RAIL', leaves: hasClock(journey?.start) ? journey!.start : null),
    WayKind.metro => (a: a, b: b, mode: 'METRO', leaves: null),
    WayKind.walk => (a: a, b: b, mode: 'WALK', leaves: null),
    WayKind.road => (a: a, b: b, mode: null, leaves: null),
  };
}

/// The ways of a trip in its own order. A day begins where they slept. Nothing leads to a place without a day while others
/// have one: nobody knows yet when that is.
List<TripWay> waysOf(List<TripItem> items, DateTime now) {
  final today = DateTime(now.year, now.month, now.day), out = <TripWay>[];
  LatLng? at(TripSpot? s) => s != null && s.placed ? LatLng(s.lat!, s.lng!) : null;
  DateTime? from(TripItem it) => tripDay(it.start) ?? tripDay(it.end);
  final on = [
    for (final it in items)
      if (it.mark != TripMark.skipped && it.status != 'cancelled') it,
  ];
  final dated = on.any((it) => from(it) != null);
  final stays = [
    for (final it in on)
      if (it.kind == ItemKind.stay && at(it.place) != null && from(it) != null) it,
  ];

  LatLng? here;
  DateTime? hereOn;
  for (final it in on) {
    final day = from(it), last = tripDay(it.end) ?? day;
    if (day == null && dated) continue;
    if (day != null && hereOn != null && day.isAfter(hereOn)) {
      final slept = stays.where((s) {
        final till = tripDay(s.end) ?? from(s)!.add(const Duration(days: 1));
        return from(s)!.isBefore(day) && !till.isBefore(day);
      }).lastOrNull;
      here = at(slept?.place) ?? here;
    }
    final travel = it.kind == ItemKind.travel;
    final when = isOver(it, now) || (!travel && day != null && day.isBefore(today))
        ? LegWhen.done
        : day != null && !day.isAfter(today)
        ? LegWhen.today
        : LegWhen.coming;
    final left = travel && hasClock(it.start) && tripTime(it.start)!.isBefore(now);
    void way(LatLng? a, LatLng? b, WayKind kind, {TripItem? journey}) {
      if (a == null || b == null || distanceM(a.latitude, a.longitude, b.latitude, b.longitude) < 40) return;
      final when_ = left && journey == null ? LegWhen.done : when;
      out.add(TripWay(a: a, b: b, kind: kind, when: when_, day: day, until: journey == null ? day : last, journey: journey));
    }

    if (travel) {
      final leaves = at(it.from), arrives = at(it.to);
      way(here, leaves, WayKind.road);
      way(leaves ?? here, arrives, _kindOf(it.mode), journey: it);
      here = arrives;
      hereOn = last;
    } else if (at(it.place) case final place?) {
      way(here, place, WayKind.road);
      here = place;
      hereOn = day;
    }
  }
  return out;
}

WayKind _kindOf(TravelMode? m) => switch (m) {
  TravelMode.flight => WayKind.air,
  TravelMode.train => WayKind.rail,
  TravelMode.metro => WayKind.metro,
  TravelMode.ferry => WayKind.water,
  TravelMode.walk => WayKind.walk,
  _ => WayKind.road,
};

/// A piece of line to draw. [strong] is the day that counts; the rest stands back.
@immutable
class DrawnWay {
  const DrawnWay(this.id, this.points, {required this.kind, required this.when, required this.strong});

  final String id;
  final List<LatLng> points;
  final WayKind kind;
  final LegWhen when;
  final bool strong;
}

/// The trip as it is drawn at one zoom.
@immutable
class TripMapModel {
  const TripMapModel(this.lines, this.journeys);

  /// [roads] in the order of [ways], null where none is known. [day] is the one that was picked; without it today counts.
  factory TripMapModel.of(List<TripWay> ways, List<RoadLeg?> roads, {required double zoom, DateTime? day}) {
    if (ways.isEmpty) return const TripMapModel([], []);
    final level = MapLevel.of(zoom);
    final dp = 156543.03 * math.cos(ways.first.a.latitude * math.pi / 180) / math.pow(2, zoom); // metres
    bool strong(TripWay w) => day == null ? w.when == LegWhen.today : w.on(day);
    int rank(TripWay w) => strong(w) ? 0 : (w.when == LegWhen.done ? 2 : 1);

    var shown = [for (var i = 0; i < ways.length; i++) i];
    if (level == MapLevel.trip) shown = _betweenTowns(ways, rank, math.max(25000, 24 * dp));
    shown.sort((a, b) => rank(ways[a]) != rank(ways[b]) ? rank(ways[a]) - rank(ways[b]) : a - b);

    List<LatLng> along(int i) {
      final w = ways[i], leg = i < roads.length ? roads[i] : null;
      if (leg != null && leg.onRoad) return leg.line;
      final flat = w.kind == WayKind.road || w.kind == WayKind.walk;
      return flat && w.metres < 30000 ? [w.a, w.b] : _curve(w.a, w.b);
    }

    final points = {for (final i in shown) i: along(i)};
    final cell = math.max(6 * dp, 12.0), long = {for (final i in shown) i: _length(points[i]!)};
    // Close by, a journey across the country would fill squares by the ten thousand: then only the part near the places counts.
    final all = long.values.fold(0.0, (sum, l) => sum + l) / cell > 25000;
    final once = _Once(cell, around: all ? [for (final i in shown) if (long[i]! < 60000) ...points[i]!] : null);
    final lines = <DrawnWay>[], journeys = <JourneyMark>[];
    for (final i in shown) {
      final w = ways[i], leg = i < roads.length ? roads[i] : null, line = points[i]!;
      final kind = w.kind == WayKind.road && leg?.mode == 'WALK' ? WayKind.walk : w.kind;
      // Close to a place the pin says it: the line ends at its tip.
      final own = _trimmed(line, 6 * dp);
      final parts = kind == WayKind.air || kind == WayKind.water ? [own] : once.of(own);
      for (final (k, p) in parts.indexed) {
        final thin = simplified(p, (level == MapLevel.trip ? 1.5 : 0.7) * dp);
        if (thin.length > 1) lines.add(DrawnWay('way_${i}_$k', thin, kind: kind, when: w.when, strong: strong(w)));
      }
      final it = w.journey;
      if (it != null && it.mode != null && kind != WayKind.walk && level != MapLevel.street && w.metres > 90 * dp) {
        journeys.add(JourneyMark(it, _middle(line), when: w.when, strong: strong(w)));
      }
    }
    return TripMapModel(lines, journeys);
  }

  final List<DrawnWay> lines;

  /// Where the sign of each journey stands: on the middle of its line.
  final List<JourneyMark> journeys;
}

@immutable
class JourneyMark {
  const JourneyMark(this.item, this.at, {required this.when, required this.strong});

  final TripItem item;
  final LatLng at;
  final LegWhen when;
  final bool strong;
}

/// One way for each two towns, the one that matters most. What stays within a town is left out.
List<int> _betweenTowns(List<TripWay> ways, int Function(TripWay) rank, double least) {
  final towns = <LatLng>[];
  int town(LatLng p) {
    final i = towns.indexWhere((t) => distanceM(t.latitude, t.longitude, p.latitude, p.longitude) < 25000);
    if (i >= 0) return i;
    towns.add(p);
    return towns.length - 1;
  }

  final best = <(int, int), int>{};
  for (final (i, w) in ways.indexed) {
    if (w.metres < least) continue;
    final a = town(w.a), b = town(w.b), pair = a < b ? (a, b) : (b, a), had = best[pair];
    if (a == b) continue;
    // A train beats the drive that runs beside it.
    int worth(TripWay x) => rank(x) * 2 + (x.journey == null ? 1 : 0);
    if (had == null || worth(w) < worth(ways[had])) best[pair] = i;
  }
  return best.values.toList();
}

double _length(List<LatLng> p) {
  var sum = 0.0;
  for (var i = 1; i < p.length; i++) {
    sum += distanceM(p[i - 1].latitude, p[i - 1].longitude, p[i].latitude, p[i].longitude);
  }
  return sum;
}

LatLng _between(LatLng a, LatLng b, double t) =>
    LatLng(a.latitude + (b.latitude - a.latitude) * t, a.longitude + (b.longitude - a.longitude) * t);

LatLng _middle(List<LatLng> p) {
  var left = _length(p) / 2;
  for (var i = 1; i < p.length; i++) {
    final d = distanceM(p[i - 1].latitude, p[i - 1].longitude, p[i].latitude, p[i].longitude);
    if (d >= left) return d == 0 ? p[i] : _between(p[i - 1], p[i], left / d);
    left -= d;
  }
  return p.last;
}

/// A gentle bow from [a] to [b]: a flight, or a way nobody knows the road of.
List<LatLng> _curve(LatLng a, LatLng b) {
  final k = math.cos((a.latitude + b.latitude) / 2 * math.pi / 180);
  final dx = (b.longitude - a.longitude) * k, dy = b.latitude - a.latitude;
  // It bows to the north, or to the west when it leads north or south, whichever way it is travelled.
  final up = dx.abs() > 0.2 * dy.abs() ? dx.sign : dy.sign;
  final top = LatLng((a.latitude + b.latitude) / 2 + dx * up * 0.22, (a.longitude + b.longitude) / 2 - dy * up * 0.22 / k);
  return [for (var i = 0; i <= 40; i++) _between(_between(a, top, i / 40), _between(top, b, i / 40), i / 40)];
}

/// Without its first and last [by] metres, but never less than half of it.
List<LatLng> _trimmed(List<LatLng> p, double by) {
  final cut = math.min(by, _length(p) / 4);
  List<LatLng> without(List<LatLng> p) {
    var left = cut;
    for (var i = 1; i < p.length; i++) {
      final d = distanceM(p[i - 1].latitude, p[i - 1].longitude, p[i].latitude, p[i].longitude);
      if (d > left) return [_between(p[i - 1], p[i], left / d), ...p.skip(i)];
      left -= d;
    }
    return p;
  }

  return without(without(p).reversed.toList()).reversed.toList();
}

/// The same line with fewer points: none is further than [off] metres from what is drawn (Douglas and Peucker), and never
/// more than [most] of them.
@visibleForTesting
List<LatLng> simplified(List<LatLng> p, double off, {int most = 400}) {
  if (p.length < 3) return p;
  final k = 111320 * math.cos(p.first.latitude * math.pi / 180);
  final x = [for (final q in p) q.longitude * k], y = [for (final q in p) q.latitude * 110574];
  for (var by = off; ; by *= 1.8) {
    final keep = List.filled(p.length, false)
      ..first = true
      ..last = true;
    final open = [(0, p.length - 1)];
    while (open.isNotEmpty) {
      final (a, b) = open.removeLast();
      final dx = x[b] - x[a], dy = y[b] - y[a], long = dx * dx + dy * dy;
      var worst = by * by, at = -1;
      for (var i = a + 1; i < b; i++) {
        final t = long == 0 ? 0.0 : (((x[i] - x[a]) * dx + (y[i] - y[a]) * dy) / long).clamp(0.0, 1.0);
        final ex = x[i] - x[a] - t * dx, ey = y[i] - y[a] - t * dy, d = ex * ex + ey * ey;
        if (d > worst) (worst, at) = (d, i);
      }
      if (at < 0) continue;
      keep[at] = true;
      open
        ..add((a, at))
        ..add((at, b));
    }
    final out = [
      for (final (i, q) in p.indexed)
        if (keep[i]) q,
    ];
    if (out.length <= most) return out;
  }
}

/// Remembers where lines run already, in squares of [cell] metres, and leaves out what would lie on top of one. With [around]
/// only close to these points.
class _Once {
  _Once(this.cell, {List<LatLng>? around}) {
    if (around == null) return;
    _south = _west = double.infinity;
    _north = _east = -double.infinity;
    for (final p in around) {
      _south = math.min(_south, p.latitude - 0.03);
      _north = math.max(_north, p.latitude + 0.03);
      _west = math.min(_west, p.longitude - 0.03);
      _east = math.max(_east, p.longitude + 0.03);
    }
  }

  final double cell;
  double _south = -90, _north = 90, _west = -180, _east = 180;
  bool _near(LatLng p) => p.latitude > _south && p.latitude < _north && p.longitude > _west && p.longitude < _east;

  final _taken = <(int, int)>{};
  double? _k;

  List<List<LatLng>> of(List<LatLng> line) {
    final k = _k ??= 111320 * math.cos(line.first.latitude * math.pi / 180);
    final step = cell / 2, p = <LatLng>[line.first];
    for (var i = 1; i < line.length; i++) {
      final a = line[i - 1], b = line[i];
      final n = _near(a) || _near(b) ? (distanceM(a.latitude, a.longitude, b.latitude, b.longitude) / step).ceil() : 1;
      for (var j = 1; j < n; j++) {
        p.add(_between(a, b, j / n));
      }
      p.add(b);
    }
    (int, int)? square(LatLng q) => !_near(q) ? null : ((q.longitude * k / cell).floor(), (q.latitude * 110574 / cell).floor());
    final squares = [for (final q in p) square(q)];
    final free = [
      for (final s in squares)
        if (s case (final x, final y))
          !(_taken.contains(s) ||
              _taken.contains((x - 1, y)) ||
              _taken.contains((x + 1, y)) ||
              _taken.contains((x, y - 1)) ||
              _taken.contains((x, y + 1)))
        else
          true,
    ];
    // Where two roads only cross, both stay whole; scraps between two shared parts go.
    void settle(bool which, int least) {
      for (var i = 0; i < free.length;) {
        var j = i;
        while (j < free.length && free[j] == free[i]) {
          j++;
        }
        final inside = i > 0 && j < free.length, all = i == 0 && j == free.length;
        if (free[i] == which && j - i < least && (which ? inside : !all)) free.fillRange(i, j, !which);
        i = j;
      }
    }

    if (_taken.isNotEmpty) {
      settle(false, 8);
      settle(true, 6);
    }
    _taken.addAll(squares.nonNulls);
    final out = <List<LatLng>>[];
    for (var i = 0; i < p.length; i++) {
      if (!free[i]) continue;
      if (i == 0 || !free[i - 1]) out.add([if (i > 0) p[i - 1]]);
      out.last.add(p[i]);
    }
    return out;
  }
}
