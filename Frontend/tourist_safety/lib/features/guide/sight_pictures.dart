import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/places/free_picture.dart';
import '../../core/places/place_photos.dart' show PhotoPlace;
import '../ai/assistant/chat_v2_api.dart';
import 'city_pack.dart';

/// The free picture of a place somebody opens on the map, when it is a sight of a guide: from the guides on this phone, else from
/// the server. Asked before a photo is loaded from Google, which costs.
class SightPictures {
  static SightPictures instance = SightPictures();

  /// Nobody waits longer for it. An answer that comes later is there the next time.
  static const _patience = Duration(milliseconds: 1500);

  /// What this run of the app has learnt; null: no sight of a guide, or one without a picture.
  final _known = <String, FreePicture?>{};
  final _asking = <String, Future<FreePicture?>>{};

  /// [placeId]: its number in our guide, when it is known.
  Future<FreePicture?> of(PhotoPlace place, {int? placeId}) async {
    final (:googleId, :name, :lat, :lng) = place;
    if (lat == null || lng == null || name.trim().length < 2) return null;
    final key = '${placeId ?? googleId ?? name}@${lat.toStringAsFixed(4)},${lng.toStringAsFixed(4)}';
    if (_known.containsKey(key)) return _known[key];
    if (await _onPhone(place, placeId, lat, lng) case final mine?) return _known[key] = mine;
    return (_asking[key] ??= _ask(key, place, placeId)).timeout(_patience, onTimeout: () => null);
  }

  Future<FreePicture?> _onPhone(PhotoPlace place, int? placeId, double lat, double lng) async {
    final name = _plain(place.name);
    try {
      for (final pack in await CityPacks.instance.onPhone()) {
        if (!pack.covers(lat, lng)) continue;
        for (final p in pack.places) {
          final (at, to) = (p.lat, p.lng);
          if (p.picture == null || at == null || to == null) continue;
          if (p.id == placeId ||
              (place.googleId != null && p.googlePlaceId == place.googleId) ||
              (name.isNotEmpty && _plain(p.name) == name && distanceKm(lat, lng, at, to) < 0.5)) {
            return p.picture;
          }
        }
      }
    } catch (e) {
      debugPrint('[pictures] guides on the phone not read: ${e.runtimeType}');
    }
    return null;
  }

  Future<FreePicture?> _ask(String key, PhotoPlace place, int? placeId) async {
    try {
      final res = await ChatV2Api.instance.send(
        'GET',
        '/v2/guide/photo',
        query: {
          'name': place.name.trim(),
          'lat': '${place.lat}',
          'lng': '${place.lng}',
          'google_id': ?place.googleId,
          'place_id': ?placeId?.toString(),
        },
      );
      return _known[key] = FreePicture.from((res as Map?)?['picture']);
    } catch (e) {
      debugPrint('[pictures] the guide did not answer: ${e.runtimeType}');
      return null;
    } finally {
      unawaited(_asking.remove(key));
    }
  }

  static String _plain(String s) => s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');
}
