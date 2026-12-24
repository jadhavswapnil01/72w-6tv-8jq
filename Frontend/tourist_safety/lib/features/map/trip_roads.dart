import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../trips/trip_api.dart';
import 'polyline.dart';

/// The way between two places along the roads: the line to draw, how far and how long.
@immutable
class RoadLeg {
  const RoadLeg({required this.line, required this.mode, this.metres, this.seconds, this.crowKm = 0, this.read});

  factory RoadLeg.fromJson(Map<String, Object?> j) => RoadLeg(
    line: [
      for (final p in (j['line'] as List? ?? const []).whereType<List>())
        if (p.length >= 2) LatLng((p[0] as num).toDouble(), (p[1] as num).toDouble()),
    ],
    mode: '${j['mode'] ?? 'DRIVE'}',
    metres: (j['metres'] as num?)?.toInt(),
    seconds: (j['seconds'] as num?)?.toInt(),
    crowKm: (j['crow_km'] as num?)?.toDouble() ?? 0,
    read: DateTime.now(),
  );

  factory RoadLeg.kept(Map<String, Object?> j) => RoadLeg(
    line: decodePolyline('${j['l'] ?? ''}'),
    mode: '${j['m']}',
    metres: j['d'] as int?,
    seconds: j['s'] as int?,
    crowKm: (j['c'] as num?)?.toDouble() ?? 0,
    read: DateTime.fromMillisecondsSinceEpoch(j['t'] as int? ?? 0),
  );

  Map<String, Object?> toKeep() => {
    'l': encodePolyline(line),
    'm': mode,
    'd': ?metres,
    's': ?seconds,
    'c': crowKm,
    't': read?.millisecondsSinceEpoch,
  };

  /// Points to draw (empty for a leg too far to drive: draw a straight arc).
  final List<LatLng> line;

  /// DRIVE or WALK, RAIL or METRO.
  final String mode;
  final int? metres;
  final int? seconds;

  /// As the crow flies, for a leg without a road line.
  final double crowKm;

  /// When the server sent it. Google lets its lines be kept for 30 days; one that could not be drawn is asked for again
  /// the next day.
  final DateTime? read;

  bool fresh(DateTime now) => read != null && now.difference(read!) < Duration(days: onRoad ? 29 : 1);

  bool get onRoad => line.length > 1;
  double get km => metres != null ? metres! / 1000 : crowKm;

  /// "7.4 km", "850 m".
  String get distanceText => km < 1 ? '${(km * 1000).round().clamp(10, 999)} m' : '${km.toStringAsFixed(km < 10 ? 1 : 0)} km';

  /// "18 min", "1 h 5 min".
  String? get timeText {
    final s = seconds;
    if (s == null) return null;
    final m = (s / 60).round().clamp(1, 100000);
    return m < 60 ? '$m min' : (m % 60 == 0 ? '${m ~/ 60} h' : '${m ~/ 60} h ${m % 60} min');
  }
}

/// A way to ask for. Without a [mode] the server takes the one that fits: on foot when it is close, else by car. RAIL and METRO
/// follow the railway; [leaves] is when the train does, as on the ticket.
typedef RoadAsk = ({LatLng a, LatLng b, String? mode, String? leaves});

/// Roads between the stops of the trip, and from where the traveller is to a stop. The server draws them from
/// Google's routes; what has been drawn once is kept on the phone, so the map shows it at once the next time.
class TripRoads {
  TripRoads._();
  static final TripRoads instance = TripRoads._();

  static const _prefsKey = 'trip_roads_v2';
  static const _keep = 120;

  /// So many the server takes at once.
  static const _atOnce = 30;

  final Map<String, RoadLeg> _memory = {};
  final Map<String, ({RoadLeg leg, DateTime at})> _near = {};
  bool _loaded = false;

  String _key(LatLng a, LatLng b, String? mode, {int digits = 4}) =>
      '${a.latitude.toStringAsFixed(digits)},${a.longitude.toStringAsFixed(digits)}>'
      '${b.latitude.toStringAsFixed(digits)},${b.longitude.toStringAsFixed(digits)}|${mode ?? ''}';

  Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance(), now = DateTime.now();
      unawaited(prefs.remove('trip_roads_v1'));
      final raw = prefs.getString(_prefsKey);
      if (raw == null) return;
      for (final e in (jsonDecode(raw) as Map).entries) {
        final leg = RoadLeg.kept((e.value as Map).cast<String, Object?>());
        if (leg.fresh(now)) _memory['${e.key}'] = leg;
      }
    } catch (e) {
      debugPrint('[roads] cache unreadable: $e');
    }
  }

  Future<void> _save() async {
    try {
      while (_memory.length > _keep) {
        _memory.remove(_memory.keys.first);
      }
      await (await SharedPreferences.getInstance()).setString(
        _prefsKey,
        jsonEncode({for (final e in _memory.entries) e.key: e.value.toKeep()}),
      );
    } catch (_) {}
  }

  /// What is already known for these legs (a straight list of nulls on a first run): instant, no network.
  Future<List<RoadLeg?>> known(List<({LatLng a, LatLng b})> pairs) => along(_asks(pairs), ask: false);

  static List<RoadAsk> _asks(List<({LatLng a, LatLng b})> pairs) => [
    for (final p in pairs) (a: p.a, b: p.b, mode: null, leaves: null),
  ];

  /// The roads for every leg, the known ones from the phone and the rest from the server. Legs the server could
  /// not draw come back as null.
  Future<List<RoadLeg?>> legs(List<({LatLng a, LatLng b})> pairs) => along(_asks(pairs));

  /// The same for ways of any kind; null stays null. Without [ask] only what the phone has.
  Future<List<RoadLeg?>> along(List<RoadAsk?> ways, {bool ask = true}) async {
    await _load();
    final now = DateTime.now();
    final out = [
      for (final w in ways)
        if (w == null) null else if (_memory[_key(w.a, w.b, w.mode)] case final leg? when leg.fresh(now)) leg else null,
    ];
    if (!ask) return out;
    bool rail(int i) => ways[i]!.mode == 'RAIL' || ways[i]!.mode == 'METRO';
    final missing = [for (var i = 0; i < ways.length; i++) if (ways[i] != null && out[i] == null) i];
    // Railways apart: a server that does not know them yet still draws the roads.
    final groups = [missing.where((i) => !rail(i)).toList(), missing.where(rail).toList()];
    final asked = [
      for (final g in groups)
        for (var k = 0; k < g.length; k += _atOnce) _read(ways, g.skip(k).take(_atOnce).toList(), out),
    ];
    if ((await Future.wait(asked)).contains(true)) unawaited(_save());
    return out;
  }

  /// Asks for the ways at [missing] and puts them into [out]. True when something came.
  Future<bool> _read(List<RoadAsk?> ways, List<int> missing, List<RoadLeg?> out) async {
    try {
      final got = await TripApi.instance.roadLegs([
        for (final i in missing)
          {
            'a': [ways[i]!.a.latitude, ways[i]!.a.longitude],
            'b': [ways[i]!.b.latitude, ways[i]!.b.longitude],
            'mode': ?ways[i]!.mode,
            'leaves': ?ways[i]!.leaves,
          },
      ]);
      for (final g in got) {
        final at = (g['i'] as num?)?.toInt();
        if (at == null || at < 0 || at >= missing.length) continue;
        final i = missing[at];
        final leg = RoadLeg.fromJson(g);
        out[i] = leg;
        final key = _key(ways[i]!.a, ways[i]!.b, ways[i]!.mode);
        _memory.remove(key); // to the end: the oldest go first
        _memory[key] = leg;
      }
      return got.isNotEmpty;
    } catch (e) {
      debugPrint('[roads] not drawn: $e');
      return false;
    }
  }

  /// The way from where the traveller is to [to] by [mode] (DRIVE or WALK), kept for five minutes.
  Future<RoadLeg?> from(LatLng here, LatLng to, {String mode = 'DRIVE'}) async {
    final key = _key(here, to, mode, digits: 3);
    final hit = _near[key];
    if (hit != null && DateTime.now().difference(hit.at) < const Duration(minutes: 5)) return hit.leg;
    try {
      final got = await TripApi.instance.roadLegs([
        {
          'a': [here.latitude, here.longitude],
          'b': [to.latitude, to.longitude],
          'mode': mode,
        },
      ]);
      if (got.isEmpty) return null;
      final leg = RoadLeg.fromJson(got.first);
      _near[key] = (leg: leg, at: DateTime.now());
      return leg;
    } catch (e) {
      debugPrint('[roads] no way from here: $e');
      return null;
    }
  }
}
