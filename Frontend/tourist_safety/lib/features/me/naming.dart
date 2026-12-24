// lib/features/me/naming.dart
//
// Which place a stay was at: every place that comes into question gets points, the points become chances, and "somewhere nobody knows"
// is always one of them. The same as Backend/server/intel/me/naming.py, where the reasons stand.
import 'dart:math' as math;

import '../trips/trip_plan.dart';
import 'timeline.dart';

const sureEnough = 0.6;
const _unknown = 1.2;
const placeSize = <String, double>{
  'nature': 350, 'park': 300, 'beach': 500, 'lake': 400, 'trek': 800, 'wildlife': 1500, 'viewpoint': 150, 'heritage': 180, 'museum': 100, //
  'religious': 120, 'market': 250, 'shopping': 150, 'food': 40, 'hotel': 60, 'station': 300, 'airport': 1200,
};
const _eat = {'food', 'restaurant', 'cafe'};

/// The time of a plan ("2026-12-21T06:15"); a bare day counts as [hour]:00.
DateTime? planTime(String? v, [int hour = 12]) {
  if (v == null || v.isEmpty) return null;
  final t = DateTime.tryParse(v);
  if (t == null) return null;
  return v.length > 10 ? DateTime.utc(t.year, t.month, t.day, t.hour, t.minute) : DateTime.utc(t.year, t.month, t.day, hour);
}

DateTime? planDay(String? v) => dayStart(planTime(v));
DateTime? dayStart(DateTime? t) => t == null ? null : DateTime.utc(t.year, t.month, t.day);
bool planHasTime(String? v) => v != null && v.length > 10;

/// A place that comes into question. [kind]: visit, stay or station from the plan, else known (from the guide).
class Spot {
  const Spot(this.name, this.lat, this.lng, {this.kind = 'known', this.category = '', this.item, this.start, this.end, this.weight = 1});

  final String name, kind, category;
  final double lat, lng, weight;
  final String? item;
  final DateTime? start, end;

  double get size => placeSize[category] ?? (kind == 'station' ? 300 : kind == 'visit' ? 120 : 60);
}

class Named {
  const Named(this.spot, this.sure, this.metres);

  final Spot spot;
  final double sure, metres;
}

/// The places of a plan: sights, stays, and where each journey begins and ends.
List<Spot> spotsOf(TripPlan? plan) {
  final out = <Spot>[];
  void add(TripSpot? p, String kind, TripItem it, String? start, String? end, String category) {
    if (p == null || !p.placed) return;
    out.add(
      Spot(
        p.name,
        p.lat!,
        p.lng!,
        kind: kind,
        category: category.isNotEmpty ? category : p.category ?? '',
        item: it.id,
        start: planTime(start),
        end: planHasTime(end) ? planTime(end) : null,
      ),
    );
  }

  for (final it in plan?.items ?? const <TripItem>[]) {
    if (it.status == 'cancelled') continue;
    if (it.kind == ItemKind.travel) {
      final hub = it.mode == TravelMode.flight ? 'airport' : 'station';
      add(it.from, 'station', it, it.start, it.start, hub);
      add(it.to, 'station', it, it.end ?? it.start, it.end ?? it.start, hub);
    } else {
      add(it.place, it.kind.name, it, it.start, it.end, it.kind == ItemKind.stay ? 'hotel' : '');
    }
  }
  return out;
}

bool _night(DateTime a, DateTime b) {
  final first = DateTime.utc(a.year, a.month, a.day, 22);
  return [-1, 0, 1].any((k) {
    final n = first.add(Duration(days: k)), to = n.add(const Duration(hours: 8));
    final from = a.isAfter(n) ? a : n, until = b.isBefore(to) ? b : to;
    return until.difference(from) >= const Duration(hours: 1);
  });
}

bool _within(DateTime t, DateTime a, DateTime b) => !t.isBefore(a) && !t.isAfter(b);

double _expected(Spot s, DateTime a, DateTime b) {
  const hour = Duration(hours: 1);
  switch (s.kind) {
    case 'stay':
      final here =
          s.start == null ||
          (!dayStart(s.start)!.isAfter(dayStart(b)!) && !dayStart(s.end ?? s.start!.add(const Duration(days: 1)))!.isBefore(dayStart(a)!));
      return here ? (_night(a, b) ? 12 : 5) : 1;
    case 'station':
      return s.start != null && _within(s.start!, a.subtract(hour), b.add(const Duration(hours: 4))) ? 10 : 1;
    case 'visit':
      if (s.start == null) return 6;
      final until = s.end ?? s.start!.add(const Duration(minutes: 90));
      if (!a.isAfter(until.add(hour)) && !b.isBefore(s.start!.subtract(hour))) return 12;
      final day = dayStart(s.start);
      return day == dayStart(a) || day == dayStart(b) ? 8 : 3;
  }
  final h = a.hour + a.minute / 60;
  final meal = _eat.contains(s.category) && [8.5, 13.0, 20.0].any((m) => m - 1 <= h && h <= m + 2);
  return s.weight * (meal ? 1.4 : (_night(a, b) ? 0.35 : 1));
}

double _points(Stay stay, Spot s) {
  final wide = math.max(60.0, 0.7 * stay.acc), off = metres(stay.lat, stay.lng, s.lat, s.lng);
  final beyond = math.max(0.0, off - s.size) / wide;
  if (beyond > 3) return 0;
  return _expected(s, stay.start, stay.end) * math.exp(-beyond * beyond / 2) * (1 - 0.3 * math.min(1, off / (s.size + wide)));
}

/// The most likely place of [stay]; null when nothing is near.
Named? nameOf(Stay stay, List<Spot> spots) {
  (double, Spot)? best;
  var all = _unknown;
  final points = <(double, Spot)>[];
  for (final s in spots) {
    final p = _points(stay, s);
    if (p <= 0) continue;
    points.add((p, s));
    all += p;
    if (best == null || p > best.$1) best = (p, s);
  }
  if (best == null) return null;
  final top = best.$2;
  var same = 0.0;
  for (final (p, s) in points) {
    if (metres(s.lat, s.lng, top.lat, top.lng) < 60) same += p;
  }
  return Named(top, math.min(0.98, same / all), metres(stay.lat, stay.lng, top.lat, top.lng));
}
