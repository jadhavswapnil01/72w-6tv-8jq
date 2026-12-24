// lib/features/map/route_follower.dart
//
// Where on a way the traveller is: how much of it is left, whether they left it, whether they are there. Only sums, no screen and
// no internet.
import 'dart:math' as math;

import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;

import '../../core/location/geo.dart';
import 'trip_roads.dart';

enum Follow {
  /// On the way (or not at its beginning yet).
  on,

  /// They took another road.
  off,

  /// Arrived.
  there,
}

/// The way after a reading of the position.
class FollowState {
  const FollowState({required this.way, required this.at, required this.along, required this.length, this.here, this.rough = false});

  final RoadLeg way;
  final Follow at;

  /// Metres of the line behind them, and its length.
  final double along, length;
  final LatLng? here;

  /// The last position was too rough to say more.
  final bool rough;

  double get done => length <= 0 ? 0 : (along / length).clamp(0, 1).toDouble();
  double get metresLeft => (1 - done) * (way.metres ?? length);

  /// At the pace the way was given.
  Duration? get left => way.seconds == null ? null : Duration(seconds: ((1 - done) * way.seconds!).round());
}

/// A line that can be asked where on it a point lies.
class Track {
  Track(this.line) {
    var sum = 0.0;
    for (var i = 0; i < line.length; i++) {
      if (i > 0) sum += distanceM(line[i - 1].latitude, line[i - 1].longitude, line[i].latitude, line[i].longitude);
      _at.add(sum);
    }
  }

  final List<LatLng> line;
  final List<double> _at = [];

  double get length => _at.isEmpty ? 0 : _at.last;

  /// The nearest point of the line to a position, between [from] and [to] metres along it: how far along it lies and how far beside.
  ({double along, double off}) nearest(double lat, double lng, {double from = 0, double to = double.infinity}) {
    final ky = 111195.0, kx = ky * math.cos(lat * math.pi / 180);
    var best = (along: from, off: double.infinity);
    for (var i = 1; i < line.length; i++) {
      if (_at[i] < from) continue;
      if (_at[i - 1] > to) break;
      final ax = (line[i - 1].longitude - lng) * kx, ay = (line[i - 1].latitude - lat) * ky;
      final dx = (line[i].longitude - line[i - 1].longitude) * kx, dy = (line[i].latitude - line[i - 1].latitude) * ky;
      final d2 = dx * dx + dy * dy;
      final t = d2 == 0 ? 0.0 : (-(ax * dx + ay * dy) / d2).clamp(0.0, 1.0);
      final x = ax + t * dx, y = ay + t * dy, off = math.sqrt(x * x + y * y);
      if (off < best.off) best = (along: _at[i - 1] + t * (_at[i] - _at[i - 1]), off: off);
    }
    return best;
  }

  /// The part behind [along] metres and the part ahead; they meet in one point.
  (List<LatLng>, List<LatLng>) cut(double along) {
    if (line.length < 2 || along <= 0) return (const [], line);
    if (along >= length) return (line, const []);
    final i = _at.indexWhere((m) => m > along), a = line[i - 1], b = line[i];
    final t = (along - _at[i - 1]) / (_at[i] - _at[i - 1]);
    final p = LatLng(a.latitude + (b.latitude - a.latitude) * t, a.longitude + (b.longitude - a.longitude) * t);
    return ([...line.take(i), p], [p, ...line.skip(i)]);
  }

  /// The first stretch after [after] metres that lies [inside] something.
  ({double from, double to})? stretch(bool Function(LatLng p) inside, {double after = 0, double step = 30}) {
    double? from;
    for (var i = 1; i < line.length; i++) {
      final a = line[i - 1], b = line[i], long = _at[i] - _at[i - 1];
      if (_at[i] < after) continue;
      final n = math.max(1, (long / step).ceil());
      for (var k = i == 1 ? 0 : 1; k <= n; k++) {
        final m = _at[i - 1] + long * k / n;
        if (m < after) continue;
        final t = k / n;
        final hit = inside(LatLng(a.latitude + (b.latitude - a.latitude) * t, a.longitude + (b.longitude - a.longitude) * t));
        if (hit) from ??= m;
        if (!hit && from != null) return (from: from, to: m);
      }
    }
    return from == null ? null : (from: from, to: length);
  }
}

/// Follows one way. Readings go in with [onFix], in their order.
class RouteFollower {
  RouteFollower(this.way, {required this.to, List<RoadLeg> others = const []})
    : track = Track(way.line),
      _others = [
        for (final o in others)
          if (!identical(o, way) && o.onRoad) o,
      ];

  /// Beside the way by more than this, or by twice the accuracy: another road.
  static const beside = 35.0;

  /// A position worse than this says nothing about roads.
  static const tooRough = 120.0;

  /// The place itself: a way ends on the road in front of it.
  final LatLng to;
  RoadLeg way;
  Track track;

  /// The other ways that were offered. Whoever takes one of them is on it.
  final List<RoadLeg> _others;

  /// They have been on the way. Before that they may come out of a building beside it.
  bool _joined = false;
  double? _startOff;
  double _along = 0;
  Follow _at = Follow.on;
  ({LatLng at, DateTime since, int count})? _left;

  /// The last readings beside the way, at most four: their middle jitters less than each of them.
  final List<LatLng> _beside = [];

  FollowState get state => FollowState(way: way, at: _at, along: _along, length: track.length);

  FollowState onFix(double lat, double lng, double accuracy, DateTime at) {
    final here = LatLng(lat, lng);
    FollowState now({bool rough = false}) => FollowState(way: way, at: _at, along: _along, length: track.length, here: here, rough: rough);
    if (_at == Follow.there) return now();
    if (accuracy > tooRough) return now(rough: true);

    final may = math.max(beside, 2 * accuracy);
    // Close to where they were on it: a way may use the same street twice.
    var p = track.nearest(lat, lng, from: _along - 100, to: _along + 600);
    if (p.off > may) p = track.nearest(lat, lng);
    final goal = distanceM(lat, lng, to.latitude, to.longitude);
    // Its end is reached, or the place itself with little of the way left (one that leads past it goes on).
    if (goal <= math.max(30, accuracy) && track.length - p.along < 250 || p.off <= may && track.length - p.along <= math.max(20, accuracy)) {
      _at = Follow.there;
      _along = track.length;
      return now();
    }
    if (p.off <= may) {
      _joined = true;
      _left = null;
      _beside.clear();
      _along = p.along;
      _at = Follow.on;
      return now();
    }
    _startOff ??= p.off;
    if (!_joined && p.off <= _startOff! + 60) return now();

    final left = _left = (at: _left?.at ?? here, since: _left?.since ?? at, count: (_left?.count ?? 0) + 1);
    // Another one of the ways they saw: they chose it with their feet.
    if (left.count >= 2) {
      for (final o in _others) {
        final t = Track(o.line), q = t.nearest(lat, lng);
        if (q.off > may) continue;
        _others
          ..remove(o)
          ..add(way);
        way = o;
        track = t;
        _along = q.along;
        _at = Follow.on;
        _left = null;
        _beside.clear();
        _joined = true;
        return now();
      }
    }
    // One wild reading is none, and neither is a position that jumps while they stand.
    _beside.add(here);
    if (_beside.length > 4) _beside.removeAt(0);
    final n = _beside.length;
    final mid = LatLng(_beside.fold(0.0, (s, p) => s + p.latitude) / n, _beside.fold(0.0, (s, p) => s + p.longitude) / n);
    final moved = distanceM(left.at.latitude, left.at.longitude, mid.latitude, mid.longitude) > math.max(25, accuracy);
    if (moved && (left.count >= 3 || left.count == 2 && at.difference(left.since) >= const Duration(seconds: 15))) _at = Follow.off;
    return now();
  }
}
