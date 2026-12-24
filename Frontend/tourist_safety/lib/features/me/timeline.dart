// lib/features/me/timeline.dart
//
// Positions and movement become stays and moves, on the phone itself. The server reads a day the same way
// (Backend/server/intel/me/timeline.py, where the reasons for the rules stand): a rule changed there is changed here.
//
// Every time is the clock on the wall in India, kept as a UTC DateTime: a phone set to another zone reads the same day.
import 'dart:math' as math;

const roughM = 300.0, nearM = 120.0, strollM = 200.0;
const stayFor = Duration(minutes: 10), stopFor = Duration(minutes: 3);
const again = Duration(minutes: 12), back = Duration(minutes: 30), unseen = Duration(minutes: 45);
const jumpKmh = 40.0, jumpM = 300.0;
const jam = Duration(minutes: 45);
const vehicleKmh = 12.0, walkKmh = 7.0, airKmh = 250.0;

/// The clock on the wall in India at this moment, whatever zone the phone is set to.
DateTime indiaClock(DateTime at) => at.toUtc().add(const Duration(hours: 5, minutes: 30));

class Fix {
  const Fix(this.at, this.lat, this.lng, [this.acc = 30]);

  final DateTime at;
  final double lat, lng, acc;
}

/// From [at] on the phone felt this: still, walk, run, cycle, vehicle; "" when it does not know.
class Motion {
  const Motion(this.at, this.how);

  final DateTime at;
  final String how;
}

sealed class Part {
  DateTime get start;
  DateTime get end;
}

class Stay extends Part {
  Stay(this.start, this.end, this.until, this.lat, this.lng, this.acc, this.seen, {this.young = false});

  @override
  final DateTime start, end;

  /// The last time a position, also a rough one, fitted to it.
  final DateTime until;
  final double lat, lng, acc;
  final int seen;

  /// Nothing says that they left.
  bool open = false;

  /// Only a few minutes so far.
  final bool young;
}

class Move extends Part {
  Move(this.start, this.end, this.km, this.kmh, this.top, this.by, this.path, this.open);

  @override
  final DateTime start, end;
  final double km, kmh, top;

  /// walk, cycle, road, air.
  final String by;
  final List<Fix> path;
  final bool open;
}

double metres(double aLat, double aLng, double bLat, double bLng) {
  const rad = math.pi / 180;
  final la = aLat * rad, lb = bLat * rad;
  final s = math.sin((lb - la) / 2), t = math.sin((bLng - aLng) * rad / 2);
  return 12742000.0 * math.asin(math.min(1, math.sqrt(s * s + math.cos(la) * math.cos(lb) * t * t)));
}

double _off(Fix a, Fix b) => metres(a.lat, a.lng, b.lat, b.lng);
double _hours(Duration d) => d.inMicroseconds / Duration.microsecondsPerHour;
double minutesOf(Duration d) => d.inMicroseconds / Duration.microsecondsPerMinute;
DateTime _min(DateTime a, DateTime b) => b.isBefore(a) ? b : a;
DateTime _max(DateTime a, DateTime b) => b.isAfter(a) ? b : a;

class _Spot {
  _Spot(Fix f, {this.fast = false})
    : start = f.at,
      end = f.at,
      until = f.at,
      seenAt = f.at,
      lat = f.lat,
      lng = f.lng,
      acc = math.max(f.acc, 10) {
    _w = 1 / (acc * acc);
  }

  final bool fast;
  DateTime start, end, until, seenAt;
  double lat, lng, acc;
  int seen = 1;
  late double _w;

  bool holds(Fix f) => metres(lat, lng, f.lat, f.lng) <= nearM + f.acc + acc;

  void add(Fix f) {
    final a = math.max(f.acc, 10.0), w = 1 / (a * a);
    lat += (f.lat - lat) * w / (_w + w);
    lng += (f.lng - lng) * w / (_w + w);
    _w += w;
    if (f.acc <= math.max(roughM, 2 * acc)) end = seenAt = f.at;
    acc = math.min(acc, a);
    until = f.at;
    seen++;
  }

  void join(_Spot o) {
    final share = o._w / (_w + o._w);
    lat += (o.lat - lat) * share;
    lng += (o.lng - lng) * share;
    _w += o._w;
    acc = math.min(acc, o.acc);
    end = o.end;
    until = o.until;
    seen += o.seen;
  }
}

/// How many minutes between [a] and [b] the phone felt what.
Map<String, double> feeling(List<Motion> motions, DateTime a, DateTime b) {
  final out = <String, double>{};
  for (var i = 0; i < motions.length; i++) {
    final m = motions[i], end = i + 1 < motions.length ? motions[i + 1].at : b;
    final minutes = minutesOf(_min(end, b).difference(_max(m.at, a)));
    if (minutes > 0 && m.how.isNotEmpty) out[m.how] = (out[m.how] ?? 0) + minutes;
  }
  return out;
}

/// What the phone felt at [at]; "" when that is not known.
String movingAt(List<Motion> motions, DateTime at) => motions.lastWhere((m) => !m.at.isAfter(at), orElse: () => Motion(at, '')).how;

double _speed(Fix a, Fix b) => _off(a, b) / 1000 / math.max(_hours(b.at.difference(a.at)), 1 / 3600);

List<Fix> _clean(List<Fix> fixes) {
  final out = <Fix>[];
  for (var i = 0; i < fixes.length; i++) {
    final f = fixes[i];
    if (out.isNotEmpty && i + 1 < fixes.length) {
      final a = out.last, b = fixes[i + 1];
      final round = _off(a, f) + _off(f, b) - _off(a, b);
      if (round > 2 * jumpM + f.acc + a.acc + b.acc && math.max(_speed(a, f), _speed(f, b)) > math.max(jumpKmh, 3 * _speed(a, b))) continue;
    }
    out.add(f);
  }
  return out;
}

/// How long [m] metres usually take: on foot when it is near, else by road.
Duration wayTime(double m) =>
    Duration(microseconds: (m / 1000 / (m < 1200 ? 4.5 : m < 30000 ? 22.0 : 50.0) * Duration.microsecondsPerHour).round());

DateTime _left(_Spot p, Fix f, List<Motion> motions) {
  const moves = {'walk', 'run', 'cycle', 'vehicle'};
  final felt = motions.where((m) => m.at.isAfter(p.end) && m.at.isBefore(f.at) && moves.contains(m.how)).firstOrNull;
  final how = movingAt(motions, p.end);
  if (felt != null && how == 'still') return felt.at;
  if (how == 'vehicle' || (p.seen == 1 && p.fast && how.isEmpty)) return p.end;
  final way = wayTime(math.max(0, metres(p.lat, p.lng, f.lat, f.lng) - nearM));
  return _max(p.end, _min(f.at.subtract(way), p.end.add(unseen)));
}

List<_Spot> _spots(List<Fix> fixes, List<Motion> motions) {
  final out = <_Spot>[];
  Fix? before;
  for (final f in fixes) {
    if (out.isNotEmpty && out.last.holds(f)) {
      out.last.add(f);
    } else if (out.length > 1 && out.last.seen == 1 && out[out.length - 2].holds(f) && f.at.difference(out[out.length - 2].seenAt) <= back) {
      out.removeLast();
      out.last.add(f);
    } else {
      if (out.isNotEmpty) out.last.end = _left(out.last, f, motions);
      out.add(_Spot(f, fast: before != null && _speed(before, f) >= walkKmh));
    }
    before = f;
  }
  return out;
}

bool _stands(_Spot p, List<Motion> motions) {
  final lasted = p.end.difference(p.start);
  return lasted >= jam || (feeling(motions, p.start, p.end)['vehicle'] ?? 0) < 0.6 * math.max(1, minutesOf(lasted));
}

List<_Spot> _stays(List<Fix> fixes, List<Motion> motions) {
  final out = <_Spot>[];
  for (final p in _spots(fixes, motions)) {
    if (p.end.difference(p.start) < stopFor) continue;
    final last = out.lastOrNull;
    if (last != null && metres(last.lat, last.lng, p.lat, p.lng) <= strollM + math.min(p.acc, 200) && p.start.difference(last.end) <= again) {
      last.join(p);
    } else {
      out.add(p);
    }
  }
  return [
    for (final p in out)
      if ((p.end.difference(p.start) >= stayFor || identical(p, out.last)) && _stands(p, motions)) p,
  ];
}

String _by(List<Fix> path, List<Motion> motions, double kmh, double top) {
  if (top >= airKmh && _off(path.first, path.last) > 80000) return 'air';
  final felt = feeling(motions, path.first.at, path.last.at)..remove('still');
  final known = felt.values.fold(0.0, (a, b) => a + b);
  if (known >= 0.3 * minutesOf(path.last.at.difference(path.first.at)) && top < 45) {
    if (felt.isEmpty) return 'road';
    final how = felt.entries.reduce((a, b) => b.value > a.value ? b : a).key;
    return how != 'vehicle' && top <= vehicleKmh * 2 ? (how == 'cycle' ? 'cycle' : 'walk') : 'road';
  }
  return top <= walkKmh && kmh <= walkKmh ? 'walk' : 'road';
}

Move? _move(List<Fix> path, List<Motion> motions, bool open) {
  if (path.length < 2) return null;
  var km = 0.0, top = 0.0, last = path.first;
  for (final f in path.skip(1)) {
    final d = _off(last, f), hours = _hours(f.at.difference(last.at));
    if (d <= last.acc + f.acc && !identical(f, path.last)) continue;
    if (d > last.acc + f.acc) {
      km += d / 1000;
      if (hours >= 1 / 120) top = math.max(top, (d - last.acc - f.acc) / 1000 / hours);
    }
    last = f;
  }
  final hours = _hours(path.last.at.difference(path.first.at));
  if (km < 0.15 || hours <= 0) return null;
  final kmh = km / hours;
  return Move(path.first.at, path.last.at, km, kmh, math.max(top, kmh), _by(path, motions, kmh, math.max(top, kmh)), path, open);
}

/// The stays and moves of a stretch of time, in order.
List<Part> readDay(List<Fix> all, List<Motion> felt, DateTime now) {
  final seen = <DateTime, Fix>{};
  for (final f in all) {
    if (!f.at.isAfter(now) && (seen[f.at] == null || f.acc < seen[f.at]!.acc)) seen[f.at] = f;
  }
  final fixes = _clean(seen.values.toList()..sort((a, b) => a.at.compareTo(b.at)));
  final motions = felt.where((m) => !m.at.isAfter(now)).toList()..sort((a, b) => a.at.compareTo(b.at));
  if (fixes.isEmpty) return [];
  final out = <Part>[];
  Fix? left;
  List<Fix> from(bool Function(Fix) keep) => [?left, ...fixes.where((f) => (left == null || f.at.isAfter(left.at)) && keep(f))];
  for (final p in _stays(fixes, motions)) {
    final young = p.end.difference(p.start) < stayFor;
    if (young && fixes.last.at.isAfter(p.until)) break;
    final m = _move(from((f) => !f.at.isAfter(p.start)), motions, false);
    if (m != null) out.add(m);
    out.add(Stay(p.start, p.end, p.until, p.lat, p.lng, p.acc, p.seen, young: young));
    left = Fix(p.end, p.lat, p.lng, p.acc);
  }
  final m = _move(from((_) => true), motions, true);
  if (m != null) {
    out.add(m);
  } else if (left != null) {
    (out.last as Stay).open = true;
  }
  return out;
}
