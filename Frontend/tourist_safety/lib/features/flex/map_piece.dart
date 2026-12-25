// lib/features/flex/map_piece.dart
//
// The map in our own drawing. Google's map may not be taken out of its app, so what goes into a picture is drawn from free shapes:
// around a town from OpenStreetMap (our server cuts out a small piece), for a whole journey from Natural Earth, which the app carries.
// No border is drawn anywhere.
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../ai/assistant/chat_v2_api.dart';
import 'telling.dart';

/// A point of the world, flat: x to the east, y to the south, the whole world one wide.
Offset flat(double lat, double lng) {
  final s = math.sin(lat.clamp(-85.0, 85.0) * math.pi / 180);
  return Offset(lng / 360 + 0.5, 0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi));
}

/// What of the world is seen on a sheet of [size].
@immutable
class MapView {
  const MapView(this.origin, this.scale, this.size);

  /// Everything of [points] inside [room], at least [leastKm] wide.
  factory MapView.around(Iterable<Offset> points, Size size, {Rect? room, double leastKm = 1.6}) {
    final r = room ?? Offset.zero & size;
    var box = Rect.fromPoints(points.first, points.first);
    for (final p in points) {
      box = Rect.fromLTRB(math.min(box.left, p.dx), math.min(box.top, p.dy), math.max(box.right, p.dx), math.max(box.bottom, p.dy));
    }
    // One kilometre in this measure, at this latitude.
    final lat = math.atan((math.exp(math.pi * (1 - 2 * box.center.dy)) - math.exp(-math.pi * (1 - 2 * box.center.dy))) / 2);
    final km = 1 / (40075.0 * math.cos(lat));
    final scale = math.min(r.width / math.max(box.width, leastKm * km), r.height / math.max(box.height, leastKm * km));
    return MapView(box.center - Offset(r.center.dx / scale, r.center.dy / scale), scale, size);
  }

  final Offset origin;
  final double scale;
  final Size size;

  Offset on(Offset world) => (world - origin) * scale;
  Rect get world => origin & (size / scale);

  static double _lat(double y) => math.atan((math.exp(math.pi * (1 - 2 * y)) - math.exp(-math.pi * (1 - 2 * y))) / 2) * 180 / math.pi;

  double get south => _lat(world.bottom);
  double get north => _lat(world.top);
  double get west => (world.left - 0.5) * 360;
  double get east => (world.right - 0.5) * 360;

  double get km => world.width * 40075 * math.cos((south + north) / 2 * math.pi / 180);
}

/// Shapes of a part of the world.
@immutable
class MapPiece {
  const MapPiece({
    this.land = const [],
    this.water = const [],
    this.green = const [],
    this.rivers = const [],
    this.roads = const [],
    this.rails = const [],
    this.seaAround = false,
    this.rough = false,
    this.credit,
  });

  factory MapPiece.fromJson(Map<String, Object?> j, {int digits = 5}) {
    final step = math.pow(10, digits).toDouble();
    List<List<List<Offset>>> areas(String key) => [
      for (final a in j[key] as List? ?? const []) [for (final ring in a as List) _points('$ring', step)],
    ];
    List<(int, List<Offset>)> lines(String key) => [for (final l in j[key] as List? ?? const []) ((l as List)[0] as int, _points('${l[1]}', step))];
    return MapPiece(
      land: areas('land'),
      water: [...areas('water'), ...areas('lakes')],
      green: areas('green'),
      rivers: lines('rivers'),
      roads: lines('roads'),
      rails: lines('rails'),
      seaAround: j['land'] != null,
      rough: digits < 4,
      credit: j['credit'] as String?,
    );
  }

  /// Each with its rings: the outer one first, then holes.
  final List<List<List<Offset>>> land, water, green;

  /// With their size: 1 is the largest.
  final List<(int, List<Offset>)> rivers, roads, rails;

  /// The ground is water and [land] lies in it; else the ground is land.
  final bool seaAround;

  /// Drawn for a whole country: seen from near, its coast and roads would be kilometres off.
  final bool rough;

  /// Must be readable wherever the piece is drawn.
  final String? credit;

  /// Points of the packed form in our flat measure.
  static List<Offset> _points(String s, double step) {
    final out = <Offset>[];
    var (i, lat, lng) = (0, 0, 0);
    int next() {
      var (shift, v) = (0, 0);
      int b;
      do {
        b = s.codeUnitAt(i++) - 63;
        v |= (b & 0x1f) << shift;
        shift += 5;
      } while (b >= 0x20);
      return v.isOdd ? ~(v >> 1) : v >> 1;
    }

    while (i < s.length) {
      lat += next();
      lng += next();
      out.add(flat(lat / step, lng / step));
    }
    return out;
  }
}

/// Where the pieces come from.
class MapPieces {
  MapPieces._();
  static final instance = MapPieces._();

  Future<MapPiece>? _country;
  final _near = <String, Future<MapPiece?>>{};

  Future<MapPiece> country() => _country ??= rootBundle
      .loadString('assets/flex/country.json')
      .then((s) => MapPiece.fromJson((jsonDecode(s) as Map).cast<String, Object?>(), digits: 3));

  /// So wide the drawing the app carries is right enough; nearer than this the streets come from the server.
  static const farKm = 160.0;

  /// The piece for a view: the streets of a town, else the country.
  Future<MapPiece> of(MapView v) async => v.km > farKm ? await country() : await _town(v) ?? await country();

  /// Everything several views show together, so that one piece serves them all.
  static MapView together(Iterable<MapView> views) {
    var w = views.first.world;
    for (final v in views.skip(1)) {
      w = w.expandToInclude(v.world);
    }
    return MapView(w.topLeft, 1000 / w.width, Size(1000, 1000 * w.height / w.width));
  }

  Future<MapPiece?> _town(MapView v) {
    String f(double x) => x.toStringAsFixed(4);
    final key = [v.south, v.west, v.north, v.east].map(f).join(',');
    return _near[key] ??= () async {
      try {
        final at = {'south': f(v.south), 'west': f(v.west), 'north': f(v.north), 'east': f(v.east)};
        // A town nobody asked for yet takes our server up to a minute.
        for (var i = 0; i < 6; i++) {
          final got = (await ChatV2Api.instance.send('GET', '/v2/flex/map', query: at) as Map).cast<String, Object?>();
          if (got['roads'] is List) return MapPiece.fromJson(got);
          await Future<void>.delayed(const Duration(seconds: 3));
        }
        _near.remove(key)?.ignore();
        return null;
      } catch (e) {
        debugPrint('[flex] map: $e');
        _near.remove(key)?.ignore();
        return null;
      }
    }();
  }
}

/// The way of a trip on the map: its marks and the lines between them.
@immutable
class MapWay {
  const MapWay(this.marks, this.legs);

  /// Of a trip: its places when they lie close together, its towns when it went far. [places]: always its places, with the numbers
  /// they have among all of them.
  factory MapWay.of(Telling t, {bool places = false}) {
    final placed = [
      for (final h in t.halts)
        if (h.placed) h,
    ];
    if (placed.isEmpty) return const MapWay([], []);
    final towns = <Halt>[];
    for (final h in placed) {
      if (h.town != null && (towns.isEmpty || towns.last.town != h.town)) towns.add(h);
    }
    final all = [for (final h in placed) flat(h.lat!, h.lng!)];
    final wide = !places && MapView.around(all, const Size(100, 100)).km > 60 && {for (final h in towns) h.town}.length > 1;
    final marks = <MapMark>[];
    for (final h in wide ? towns : placed) {
      final at = flat(h.lat!, h.lng!), name = wide ? h.town! : h.name;
      final again = marks.indexWhere((m) => m.name == name);
      marks.add(
        MapMark(
          at: again < 0 ? at : marks[again].at,
          name: name,
          by: h.by?.name,
          shown: again < 0,
          item: h.item,
          number: places ? t.halts.indexOf(h) + 1 : null,
        ),
      );
    }
    return MapWay(marks, [for (var i = 1; i < marks.length; i++) MapLeg(marks[i - 1].at, marks[i].at, by: marks[i].by)]);
  }

  final List<MapMark> marks;
  final List<MapLeg> legs;

  bool get drawn => marks.length > 1;
}

@immutable
class MapMark {
  const MapMark({required this.at, required this.name, this.by, this.shown = true, this.item, this.number});

  final Offset at;
  final String name;
  final String? by, item;

  /// What stands on it; without one they are counted.
  final int? number;

  /// False when they came back to a place that has its mark already.
  final bool shown;
}

/// From one mark to the next, slightly bent, so that a way there and back shows as two.
@immutable
class MapLeg {
  const MapLeg(this.a, this.b, {this.by});

  final Offset a, b;
  final String? by;

  Path on(MapView v) {
    final from = v.on(a), to = v.on(b), d = to - from;
    final bend = Offset(d.dy, -d.dx) * (by == 'flight' ? 0.24 : 0.12), mid = (from + to) / 2 + bend;
    return Path()
      ..moveTo(from.dx, from.dy)
      ..quadraticBezierTo(mid.dx, mid.dy, to.dx, to.dy);
  }
}
