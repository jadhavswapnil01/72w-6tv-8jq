// lib/features/map/map_layers.dart
//
// What the map shows besides itself, as it was last chosen for each trip.
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show MapType;
import 'package:shared_preferences/shared_preferences.dart';

import '../near/near.dart';

enum MapLook {
  plain(MapType.normal),
  satellite(MapType.hybrid),
  hills(MapType.terrain);

  const MapLook(this.type);

  final MapType type;
}

@immutable
class MapLayers {
  const MapLayers({
    this.stops = true,
    this.roads = true,
    this.done = true,
    this.saved = false,
    this.zones = true,
    this.notes = true,
    this.people = false,
    this.traffic = false,
    this.look = MapLook.plain,
  });

  /// The trip: its places, the ways between them, what is over already.
  final bool stops, roads, done;
  final bool saved;

  /// Risk zones, and what is good to know. Taken away only until the app is opened again: nobody should forget that they are off.
  /// Warnings come all the same.
  final bool zones, notes;

  /// Who shares their live location with one of the traveller's groups.
  final bool people;
  final bool traffic;
  final MapLook look;

  MapLayers copyWith({bool? stops, bool? roads, bool? done, bool? saved, bool? zones, bool? notes, bool? people, bool? traffic, MapLook? look}) =>
      MapLayers(
        stops: stops ?? this.stops,
        roads: roads ?? this.roads,
        done: done ?? this.done,
        saved: saved ?? this.saved,
        zones: zones ?? this.zones,
        notes: notes ?? this.notes,
        people: people ?? this.people,
        traffic: traffic ?? this.traffic,
        look: look ?? this.look,
      );

  /// Nothing was added and nothing taken away.
  bool get usual => stops && roads && done && zones && notes && more == 0;

  /// How many things were asked onto the map.
  int get more => [saved, people, traffic, look != MapLook.plain].where((on) => on).length;

  factory MapLayers.fromJson(Map<String, Object?> j) => MapLayers(
    stops: j['stops'] != false,
    roads: j['roads'] != false,
    done: j['done'] != false,
    saved: j['saved'] == true,
    people: j['people'] == true,
    traffic: j['traffic'] == true,
    look: MapLook.values.asNameMap()[j['look']] ?? MapLook.plain,
  );

  Map<String, Object?> toJson() => {
    if (!stops) 'stops': false,
    if (!roads) 'roads': false,
    if (!done) 'done': false,
    if (saved) 'saved': true,
    if (people) 'people': true,
    if (traffic) 'traffic': true,
    if (look != MapLook.plain) 'look': look.name,
  };
}

/// Remembers it on the phone, with the kinds of places that were looked for last. Goes with the account.
abstract final class MapMemory {
  static const _key = 'map_show_v1', _trips = 6, _kinds = 4;

  static Future<Map<String, Object?>> _read() async {
    try {
      final kept = (await SharedPreferences.getInstance()).getString(_key);
      return kept == null ? {} : (jsonDecode(kept) as Map).cast<String, Object?>();
    } catch (e) {
      debugPrint('[map] what was shown: $e');
      return {};
    }
  }

  static Future<void> _write(Map<String, Object?> all) async => (await SharedPreferences.getInstance()).setString(_key, jsonEncode(all));

  static Map<String, Object?> _of(Map<String, Object?> all) => (all['trips'] as Map? ?? const {}).cast<String, Object?>();

  /// [trip] is its id; empty while there is none.
  static Future<MapLayers> of(String trip) async {
    final j = _of(await _read())[trip];
    return j is Map ? MapLayers.fromJson(j.cast<String, Object?>()) : const MapLayers();
  }

  static Future<void> keep(String trip, MapLayers layers) async {
    final all = await _read(), trips = {..._of(all)}..remove(trip);
    trips[trip] = layers.toJson();
    while (trips.length > _trips) {
      trips.remove(trips.keys.first);
    }
    await _write({...all, 'trips': trips});
  }

  /// The kinds that were looked for last, newest first.
  static Future<List<NearKind>> used() async => [for (final k in (await _read())['used'] as List? ?? const []) ?NearKind.of(k)];

  static Future<void> use(NearKind kind) async {
    final all = await _read(), before = [for (final k in all['used'] as List? ?? const []) ?NearKind.of(k)];
    await _write({
      ...all,
      'used': [
        for (final k in [kind, ...before.where((k) => k != kind)].take(_kinds)) k.name,
      ],
    });
  }
}
