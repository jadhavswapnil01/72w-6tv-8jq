import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'places_client.dart';

/// A place as far as its photos need to know it.
typedef PhotoPlace = ({String? googleId, String name, double? lat, double? lng});

/// A photo that can be shown now, and who took it.
@immutable
class PhotoLink {
  const PhotoLink(this.url, {this.by, this.byLink, required this.at});

  factory PhotoLink.fromJson(Map<String, Object?> j) => PhotoLink(
    '${j['url']}',
    by: j['by'] as String?,
    byLink: j['link'] as String?,
    at: DateTime.fromMillisecondsSinceEpoch((j['at'] as num?)?.toInt() ?? 0),
  );

  final String url;
  final String? by;
  final String? byLink;
  final DateTime at;

  Map<String, Object?> toJson() => {'url': url, 'by': ?by, 'link': ?byLink, 'at': at.millisecondsSinceEpoch};
}

/// Photos of places from Google Maps. Every photo that is loaded is billed, so one is asked for only when it is about to
/// be seen, once a day on this phone, in one size for the small tile and the large picture.
class PlacePhotos {
  PlacePhotos({PlacesClient? client, DateTime Function()? now})
    : _client = client ?? PlacesClient.shared,
      _now = now ?? DateTime.now;

  static PlacePhotos instance = PlacePhotos();

  static const _width = 900;
  static const _store = 'place_photos';
  static const _keep = Duration(hours: 20);
  static const _pause = Duration(minutes: 5);

  /// So many photos a phone loads in [_keep], and then no more: a finger that keeps swiping costs money.
  static const _most = 60;

  final PlacesClient _client;
  final DateTime Function() _now;
  final _lists = <String, Future<List<PlacePhoto>>>{};
  final _loading = <String, Future<PhotoLink?>>{};
  final _failed = <String, DateTime>{};
  Future<Map<String, PhotoLink>>? _kept;

  static String _key(PhotoPlace p) =>
      p.googleId ?? '${p.name}@${p.lat?.toStringAsFixed(4)},${p.lng?.toStringAsFixed(4)}';

  /// The photos there are of [place]; empty when Google has none or cannot be asked.
  Future<List<PlacePhoto>> of(PhotoPlace place) async {
    final key = _key(place);
    if (_resting(key)) return const [];
    try {
      return await (_lists[key] ??= _find(place));
    } catch (e) {
      debugPrint('[photos] not found: ${e.runtimeType}');
      unawaited(_lists.remove(key)?.catchError((Object _) => const <PlacePhoto>[]));
      _failed[key] = _now();
      return const [];
    }
  }

  Future<List<PlacePhoto>> _find(PhotoPlace p) async {
    final lat = p.lat, lng = p.lng;
    final id = p.googleId ?? (lat == null || lng == null ? null : await _client.idOf(p.name, lat: lat, lng: lng));
    return id == null ? const [] : _client.photosOf(id);
  }

  /// The numbers of [place]'s photos that this phone has loaded already: showing them again costs nothing.
  Future<List<int>> kept(PhotoPlace place) async {
    final start = '${_key(place)}#', all = await (_kept ??= _load());
    return [
      for (final MapEntry(:key, :value) in all.entries)
        if (key.startsWith(start) && _now().difference(value.at) < _keep) ?int.tryParse(key.substring(start.length)),
    ]..sort();
  }

  /// Photo number [i] of [place], or null when there is none.
  Future<PhotoLink?> link(PhotoPlace place, int i) async {
    final id = '${_key(place)}#$i';
    final kept = (await (_kept ??= _load()))[id];
    if (kept != null && _now().difference(kept.at) < _keep) return kept;
    if (_resting(id)) return null;
    return _loading[id] ??= _fetch(place, i, id).whenComplete(() {
      _loading.remove(id);
    });
  }

  Future<PhotoLink?> _fetch(PhotoPlace place, int i, String id) async {
    final photo = (await of(place)).elementAtOrNull(i);
    if (photo == null) return null;
    final kept = await (_kept ??= _load());
    if (kept.values.where((l) => _now().difference(l.at) < _keep).length >= _most) return null;
    final url = await _client.photoUri(photo.name, maxWidthPx: _width);
    if (url == null) {
      _failed[id] = _now();
      return null;
    }
    final link = PhotoLink(url, by: photo.by, byLink: photo.byLink, at: _now());
    await _save(id, link);
    return link;
  }

  bool _resting(String key) => switch (_failed[key]) {
    final at? when _now().difference(at) < _pause => true,
    _ => false,
  };

  Future<Map<String, PhotoLink>> _load() async {
    try {
      final text = (await SharedPreferences.getInstance()).getString(_store);
      if (text == null) return {};
      return {
        for (final MapEntry(:key, :value) in (jsonDecode(text) as Map<String, Object?>).entries)
          if (value is Map<String, Object?>) key: PhotoLink.fromJson(value),
      };
    } catch (e) {
      debugPrint('[photos] kept links not read: ${e.runtimeType}');
      return {};
    }
  }

  Future<void> _save(String id, PhotoLink link) async {
    final kept = (await (_kept ??= _load()))
      ..remove(id)
      ..[id] = link
      ..removeWhere((_, l) => _now().difference(l.at) >= _keep);
    try {
      await (await SharedPreferences.getInstance()).setString(
        _store,
        jsonEncode({for (final e in kept.entries) e.key: e.value.toJson()}),
      );
    } catch (e) {
      debugPrint('[photos] links not kept: ${e.runtimeType}');
    }
  }
}
