import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../../app/routes.dart';
import '../../../core/location/geo.dart';
import '../../../core/location/location_service.dart' show LocationFix;
import '../city_pack.dart';
import 'tour.dart';

/// One story of a walk or a tour, and where it belongs.
@immutable
class TalkStop {
  const TalkStop({required this.id, required this.title, required this.words, this.lat, this.lng, this.box, this.reach = TourPlan.arrival});

  /// The sight's number in the guide, or the stop's place in the tour.
  final int id;
  final String title;

  /// What is read out.
  final String words;
  final double? lat, lng;

  /// South, west, north, east of something larger than a statue.
  final List<double>? box;

  /// So near it is reached, in metres from its edge.
  final double reach;

  bool get placed => lat != null && lng != null;

  /// How far it is from a point: 0 within it.
  double metresFrom(double la, double lo) {
    var (a, b) = (lat!, lng!);
    if (box case final x?) {
      // Of a lake or a hill only the middle counts: at its foot nobody is at the top yet.
      const most = 400.0;
      final dLat = most / 111320, dLng = dLat / math.max(0.2, math.cos(a * math.pi / 180));
      final (s, n) = (math.max(x[0], a - dLat), math.min(x[2], a + dLat));
      final (w, e) = (math.max(x[1], b - dLng), math.min(x[3], b + dLng));
      if (s <= n && w <= e) (a, b) = (la.clamp(s, n), lo.clamp(w, e));
    }
    return distanceM(la, lo, a, b);
  }
}

/// The stories of a walk through a town, or of a tour of one sight, in the order they are met.
@immutable
class TourPlan {
  const TourPlan({required this.key, required this.title, required this.stops, required this.route, this.intro = ''});

  /// A walk of a city guide. Null when fewer than two of its sights are in the guide on this phone.
  static TourPlan? ofWalk(CityPack pack, PackWalk walk) {
    final by = {for (final p in pack.places) p.id: p};
    final stops = [
      for (final id in walk.places)
        if (by[id] case final p? when p.lat != null && p.lng != null && p.about != null)
          TalkStop(id: id, title: p.name, words: _words(p), lat: p.lat, lng: p.lng, box: p.box, reach: _reach(p)),
    ];
    if (stops.length < 2) return null;
    return TourPlan(key: 'w${pack.id}-${walk.id}', title: walk.title, stops: stops, route: Routes.walk(pack.id, walk.id));
  }

  factory TourPlan.ofTour(TourPlace place, Tour tour) => TourPlan(
    key: '${place.id}',
    title: place.name,
    intro: tour.welcome,
    route: Routes.tour(place.id),
    stops: [for (final (i, s) in tour.stops.indexed) TalkStop(id: i, title: s.title, words: s.spoken(i + 1), lat: s.lat, lng: s.lng)],
  );

  static const arrival = 25.0;

  /// Kept with what was heard of it.
  final String key;
  final String title;
  final String intro;
  final List<TalkStop> stops;

  /// The page it is shown on.
  final String route;

  /// Whether the stories can begin by themselves: enough of the stops are on the map.
  bool get follows => stops.where((s) => s.placed).length >= 2;

  TalkStop? stop(int? id) => stops.where((s) => s.id == id).firstOrNull;

  /// How far its nearest stop is.
  double? metresFrom(double lat, double lng) =>
      stops.where((s) => s.placed).map((s) => s.metresFrom(lat, lng)).fold<double?>(null, (a, b) => a == null || b < a ? b : a);

  /// The same walk from its other end, for somebody who stands there.
  TourPlan from(double lat, double lng) {
    final (first, last) = (stops.first, stops.last);
    if (!first.placed || !last.placed || last.metresFrom(lat, lng) + 50 >= first.metresFrom(lat, lng)) return this;
    return TourPlan(key: key, title: title, intro: intro, route: route, stops: stops.reversed.toList());
  }

  /// The minutes of listening.
  int get minutes => math.max(1, (stops.fold(intro.length, (n, s) => n + s.words.length) / 850).round());
}

String _words(PackPlace p) {
  final tour = Tour.fromJson(p.tour);
  final about = p.about!;
  final extra = tour?.didYouKnow.firstOrNull ?? p.list('highlights').where((h) => h.length > 20 && !about.contains(h)).firstOrNull;
  String ended(String t) => RegExp(r'[.!?]$').hasMatch(t) ? t : '$t.';
  return ['${p.name}.', ended(about), if (extra != null) ended(extra)].join(' ');
}

double _reach(PackPlace p) => p.box != null
    ? TourPlan.arrival
    : switch (p.category) {
        'park' || 'nature' || 'zoo' || 'garden' || 'viewpoint' => 90,
        'heritage' || 'museum' || 'market' => 45,
        _ => 30,
      };

/// What happens now: a story begins, or the next stop is so far away.
@immutable
class TourStep {
  const TourStep({this.start, this.next, this.metres, this.way});

  /// The stop whose story begins now.
  final TalkStop? start;

  /// The stop to walk to; null when everything was heard.
  final TalkStop? next;

  /// To [next], as the crow flies, and in which direction: "south-west".
  final double? metres;
  final String? way;
}

/// The next stop in the order of the walk after [last], then the ones that were passed by.
TalkStop? nextStop(TourPlan p, Set<int> heard, {int? last}) {
  final from = p.stops.indexWhere((s) => s.id == last) + 1;
  return [...p.stops.skip(from), ...p.stops.take(from)].where((s) => !heard.contains(s.id)).firstOrNull;
}

/// A story begins once, when its stop is reached: the next one if it is, else whichever is. A stop the map does not know follows the
/// one before it. A position that may be a street away begins nothing.
TourStep next(TourPlan p, LocationFix f, Set<int> heard, {int? last}) {
  final to = nextStop(p, heard, last: last);
  if (to == null) return const TourStep();
  if (!to.placed) return TourStep(start: to, next: to);
  final metres = to.metresFrom(f.lat, f.lon);
  TalkStop? here;
  if (f.accuracyM <= 50) {
    var best = double.infinity;
    for (final s in p.stops) {
      if (heard.contains(s.id) || !s.placed) continue;
      final m = s.metresFrom(f.lat, f.lon);
      if (m > s.reach) continue;
      if (s.id == to.id) {
        here = s;
        break;
      }
      if (m < best) (here, best) = (s, m);
    }
  }
  return TourStep(start: here, next: to, metres: metres, way: metres < 5 ? null : compassWord(f.lat, f.lon, to.lat!, to.lng!));
}
