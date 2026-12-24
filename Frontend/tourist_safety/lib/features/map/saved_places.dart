// lib/features/map/saved_places.dart
//
// The places a traveller saved for later: on this phone at once, also without internet, and on the server so that they are there on
// the next phone. Every change can be sent twice without harm (Backend/server/intel/saved.py).
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/net/connectivity_service.dart';
import '../../core/session/session_manager.dart';
import '../ai/assistant/chat_v2_api.dart';
import '../near/near.dart' show NearKind;
import 'map_spot.dart';

@immutable
class SavedPlace {
  const SavedPlace({
    required this.key,
    required this.name,
    required this.lat,
    required this.lng,
    required this.at,
    this.gid,
    this.placeId,
    this.city,
    this.kind,
  });

  factory SavedPlace.fromJson(Map<String, Object?> j) => SavedPlace(
    key: '${j['key']}',
    name: '${j['name']}',
    lat: (j['lat']! as num).toDouble(),
    lng: (j['lng']! as num).toDouble(),
    at: (j['at'] as num?)?.toInt() ?? 0,
    gid: j['gid'] as String?,
    placeId: (j['place_id'] as num?)?.toInt(),
    city: j['city'] as String?,
    kind: j['kind'] as String?,
  );

  factory SavedPlace.of(MapSpot s, {String? kind, DateTime? now}) => SavedPlace(
    key: s.key,
    name: _short(s.name ?? 'Pinned place'),
    lat: s.at.latitude,
    lng: s.at.longitude,
    at: (now ?? DateTime.now()).millisecondsSinceEpoch,
    gid: s.googleId,
    placeId: s.placeId,
    city: s.city,
    kind: s.kind?.name ?? kind,
  );

  final String key;
  final String name;
  final double lat;
  final double lng;
  final int at;
  final String? gid;
  final int? placeId;
  final String? city;

  /// A [NearKind], or a category of our guide.
  final String? kind;

  static String _short(String s) => s.length > 160 ? s.substring(0, 160) : s;

  MapSpot get spot => MapSpot(
    at: LatLng(lat, lng),
    name: name,
    city: city,
    googleId: gid,
    placeId: placeId,
    kind: NearKind.of(kind),
    held: gid == null && placeId == null,
  );

  Map<String, Object?> toJson() => {
    'key': key,
    'name': name,
    'lat': lat,
    'lng': lng,
    'at': at,
    'gid': ?gid,
    'place_id': ?placeId,
    'city': ?city,
    'kind': ?kind,
  };
}

class SavedPlaces {
  SavedPlaces._() {
    ConnectivityService.instance.restored.listen((_) => unawaited(sync()));
    SessionManager.instance.onWipe('saved places', () async {
      _base = const [];
      _waiting.clear();
      _asked = false;
      all.value = const [];
      await (await SharedPreferences.getInstance()).remove(_key);
    });
  }

  static final instance = SavedPlaces._();
  static const _key = 'saved_places_v1';

  /// The newest first.
  final all = ValueNotifier<List<SavedPlace>>(const []);

  /// As the server has them, and what it does not know yet, in order.
  List<Map<String, Object?>> _base = const [];
  final _waiting = <Map<String, Object?>>[];
  Future<void>? _reading, _syncing;
  bool _asked = false;

  bool has(String key) => all.value.any((p) => p.key == key);

  Future<void> ready() => _reading ??= _read();

  Future<void> _read() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key);
      if (raw != null) {
        final j = (jsonDecode(raw) as Map).cast<String, Object?>();
        _base = _list(j['places']);
        _waiting.insertAll(0, _list(j['waiting']));
      }
    } catch (e) {
      debugPrint('[saved] not read: $e');
    }
    _show();
    if (!_asked) unawaited(sync());
  }

  static List<Map<String, Object?>> _list(Object? v) => [for (final x in (v as List? ?? const []).whereType<Map>()) x.cast<String, Object?>()];

  void _show() {
    final now = {for (final p in _base) '${p['key']}': p};
    for (final c in _waiting) {
      if (c['place'] case final Map p) now['${p['key']}'] = p.cast<String, Object?>();
      if (c['do'] == 'drop') now.remove(c['key']);
    }
    all.value = [for (final p in now.values) SavedPlace.fromJson(p)]..sort((a, b) => b.at.compareTo(a.at));
  }

  Future<void> _keep() async => (await SharedPreferences.getInstance()).setString(_key, jsonEncode({'places': _base, 'waiting': _waiting}));

  Future<void> save(SavedPlace p) => _change({'do': 'put', 'place': p.toJson()});

  Future<void> drop(String key) => _change({'do': 'drop', 'key': key});

  Future<void> _change(Map<String, Object?> c) async {
    await ready();
    _waiting.add(c);
    _show();
    await _keep();
    unawaited(sync());
  }

  /// Sends what waits and reads what other phones saved.
  Future<void> sync() => _syncing ??= _sync().whenComplete(() => _syncing = null);

  Future<void> _sync() async {
    await ready();
    if (!ConnectivityService.instance.current.serverUsable) return;
    do {
      final some = _waiting.take(100).toList();
      if (some.isEmpty && _asked) return;
      try {
        final got = some.isEmpty
            ? await ChatV2Api.instance.send('GET', '/v2/saved')
            : await ChatV2Api.instance.send('POST', '/v2/saved', body: {'changes': some});
        if (got is! Map) return;
        _asked = true;
        _base = _list(got['places']);
      } on ChatV2Exception catch (e) {
        final code = e.status ?? 0;
        debugPrint('[saved] not sent: $code');
        // An older server does not know it yet (404), a tired one comes back; what it will never take is let go.
        if (code != 422) return;
      } catch (e) {
        debugPrint('[saved] not sent: ${e.runtimeType}');
        return;
      }
      _waiting.removeRange(0, some.length);
      _show();
      await _keep();
    } while (_waiting.isNotEmpty);
  }
}
