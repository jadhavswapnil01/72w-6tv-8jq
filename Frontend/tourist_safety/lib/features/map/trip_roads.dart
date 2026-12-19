import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../trips/trip_api.dart';

/// The way between two places along the roads: the line to draw, how far and how long.
@immutable
class RoadLeg {
  const RoadLeg({required this.line, required this.mode, this.metres, this.seconds, this.crowKm = 0});

  factory RoadLeg.fromJson(Map<String, Object?> j) => RoadLeg(
    line: [
      for (final p in (j['line'] as List? ?? const []).whereType<List>())
        if (p.length >= 2) LatLng((p[0] as num).toDouble(), (p[1] as num).toDouble()),
    ],
    mode: '${j['mode'] ?? 'DRIVE'}',
    metres: (j['metres'] as num?)?.toInt(),
    seconds: (j['seconds'] as num?)?.toInt(),
    crowKm: (j['crow_km'] as num?)?.toDouble() ?? 0,
  );

  Map<String, Object?> toJson() => {
    'line': [for (final p in line) [p.latitude, p.longitude]],
    'mode': mode,
    'metres': metres,
    'seconds': seconds,
    'crow_km': crowKm,
  };

  /// Points to draw (empty for a leg too far to drive: draw a straight arc).
  final List<LatLng> line;

  /// DRIVE or WALK.
  final String mode;
  final int? metres;
  final int? seconds;

  /// As the crow flies, for a leg without a road line.
  final double crowKm;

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

/// Roads between the stops of the trip, and from where the traveller is to a stop. The server draws them from
/// Google's routes; what has been drawn once is kept on the phone, so the map shows it at once the next time.
class TripRoads {
  TripRoads._();
  static final TripRoads instance = TripRoads._();

  static const _prefsKey = 'trip_roads_v1';
  static const _keep = 80;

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
      final raw = (await SharedPreferences.getInstance()).getString(_prefsKey);
      if (raw == null) return;
      for (final e in (jsonDecode(raw) as Map).entries) {
        _memory['${e.key}'] = RoadLeg.fromJson((e.value as Map).cast<String, Object?>());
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
        jsonEncode({for (final e in _memory.entries) e.key: e.value.toJson()}),
      );
    } catch (_) {}
  }

  /// What is already known for these legs (a straight list of nulls on a first run): instant, no network.
  Future<List<RoadLeg?>> known(List<({LatLng a, LatLng b})> pairs) async {
    await _load();
    return [for (final p in pairs) _memory[_key(p.a, p.b, null)]];
  }

  /// The roads for every leg, the known ones from the phone and the rest from the server. Legs the server could
  /// not draw come back as null.
  Future<List<RoadLeg?>> legs(List<({LatLng a, LatLng b})> pairs) async {
    final out = await known(pairs);
    final missing = [for (var i = 0; i < pairs.length; i++) if (out[i] == null) i];
    if (missing.isEmpty) return out;
    try {
      final got = await TripApi.instance.roadLegs([
        for (final i in missing)
          {
            'a': [pairs[i].a.latitude, pairs[i].a.longitude],
            'b': [pairs[i].b.latitude, pairs[i].b.longitude],
          },
      ]);
      for (final g in got) {
        final at = (g['i'] as num?)?.toInt();
        if (at == null || at < 0 || at >= missing.length) continue;
        final i = missing[at];
        final leg = RoadLeg.fromJson(g);
        out[i] = leg;
        _memory[_key(pairs[i].a, pairs[i].b, null)] = leg;
      }
      unawaited(_save());
    } catch (e) {
      debugPrint('[roads] not drawn: $e');
    }
    return out;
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
