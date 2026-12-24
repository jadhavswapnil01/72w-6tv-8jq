import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/places/free_picture.dart';
import '../../../core/places/place_photos.dart' show PhotoPlace;
import '../../../core/session/session_manager.dart';
import '../../ai/assistant/chat_v2_api.dart';
import '../city_pack.dart';

/// Saarthi's guided tour of one place (server `kb/tour.py`): a welcome, stops in visiting order,
/// what to look for, stories a guide would tell, etiquette and a few surprising facts.
@immutable
class Tour {
  const Tour({
    required this.hook,
    required this.kind,
    required this.icon,
    required this.welcome,
    required this.stops,
    this.era,
    this.timeNeeded,
    this.etiquette = const [],
    this.didYouKnow = const [],
    this.sources = const [],
  });

  static Tour? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final j = raw.cast<String, Object?>();
    final stops = [
      for (final s in (j['stops'] as List?) ?? const [])
        if (s is Map) TourStop.fromJson(s.cast<String, Object?>()),
    ].where((s) => s.title.isNotEmpty).toList();
    if (stops.isEmpty) return null;
    List<String> strings(Object? v) => [
      for (final x in (v as List?) ?? const [])
        if ('$x'.trim().isNotEmpty) '$x'.trim(),
    ];
    return Tour(
      hook: '${j['hook'] ?? ''}'.trim(),
      kind: '${j['kind'] ?? 'other'}',
      icon: '${j['icon'] ?? 'account_balance'}',
      welcome: '${j['welcome'] ?? ''}'.trim(),
      stops: stops,
      era: _text(j['era']),
      timeNeeded: _text(j['time_needed']),
      etiquette: strings(j['etiquette']),
      didYouKnow: strings(j['did_you_know']),
      sources: [
        for (final s in (j['sources'] as List?) ?? const [])
          if (s is Map && _text(s['label']) != null)
            (label: _text(s['label'])!, url: _text(s['url']), licence: _text(s['licence'])),
      ],
    );
  }

  final String hook;
  final String kind;
  final String icon;
  final String welcome;
  final List<TourStop> stops;
  final String? era;
  final String? timeNeeded;
  final List<String> etiquette;
  final List<String> didYouKnow;
  final List<({String label, String? url, String? licence})> sources;
}

@immutable
class TourStop {
  const TourStop({
    required this.title,
    required this.icon,
    required this.points,
    required this.story,
    this.lookFor,
    this.lat,
    this.lng,
  });

  factory TourStop.fromJson(Map<String, Object?> j) => TourStop(
    title: '${j['title'] ?? ''}'.trim(),
    icon: '${j['icon'] ?? 'info'}',
    points: [
      for (final p in (j['points'] as List?) ?? const [])
        if ('$p'.trim().isNotEmpty) '$p'.trim(),
    ],
    story: '${j['story'] ?? ''}'.trim(),
    lookFor: _text(j['look_for']),
    lat: (j['lat'] as num?)?.toDouble(),
    lng: (j['lng'] as num?)?.toDouble(),
  );

  final String title;
  final String icon;
  final List<String> points;
  final String story;
  final String? lookFor;

  /// Where it stands, when the map knows it by name.
  final double? lat, lng;

  /// What the audio guide says at this stop.
  String spoken(int n) => [
    'Stop $n. $title.',
    if (story.isNotEmpty) story else ...points,
    if (lookFor case final l?) 'Look for this: $l',
  ].join(' ');
}

/// The place a tour is about, with the tiles a visitor needs (hours, tickets).
@immutable
class TourPlace {
  const TourPlace({
    required this.id,
    required this.name,
    required this.category,
    this.city,
    this.cityId,
    this.lat,
    this.lng,
    this.hours,
    this.tickets,
    this.googlePlaceId,
    this.picture,
  });

  static TourPlace? fromJson(Object? raw) {
    if (raw is! Map || raw['id'] is! num) return null;
    final j = raw.cast<String, Object?>();
    return TourPlace(
      id: (j['id'] as num).toInt(),
      name: '${j['name'] ?? ''}',
      category: '${j['category'] ?? 'sight'}',
      city: _text(j['city']),
      cityId: (j['city_id'] as num?)?.toInt(),
      lat: (j['lat'] as num?)?.toDouble(),
      lng: (j['lng'] as num?)?.toDouble(),
      hours: _text(j['hours']),
      tickets: _text(j['tickets']),
      googlePlaceId: _text(j['google_place_id']),
      picture: FreePicture.from(j['picture']),
    );
  }

  factory TourPlace.ofPack(PackPlace p, {String? city, int? cityId}) => TourPlace(
    id: p.id,
    name: p.name,
    category: p.category,
    city: city,
    cityId: cityId,
    lat: p.lat,
    lng: p.lng,
    hours: p.field('hours') ?? p.hours,
    tickets: p.field('tickets'),
    googlePlaceId: p.googlePlaceId,
    picture: p.picture,
  );

  final int id;
  final String name;
  final String category;
  final String? city;
  final int? cityId;
  final double? lat;
  final double? lng;
  final String? hours;
  final String? tickets;
  final String? googlePlaceId;
  final FreePicture? picture;

  /// How Google's photos of it are found.
  PhotoPlace get photos => (googleId: googlePlaceId, name: name, lat: lat, lng: lng);
}

String? _text(Object? v) => v == null || '$v'.trim().isEmpty ? null : '$v'.trim();

/// Where a tour is on its way to the screen.
sealed class TourState {
  const TourState();
}

class TourLoading extends TourState {
  const TourLoading();
}

/// The server is writing it (the first visitor waits under a minute).
class TourWriting extends TourState {
  const TourWriting(this.place);

  final TourPlace? place;
}

class TourReady extends TourState {
  const TourReady(this.place, this.tour, {this.saved = false});

  final TourPlace place;
  final Tour tour;

  /// Read from the phone (the guide pack or an earlier visit); a fresher one may follow.
  final bool saved;
}

class TourMissing extends TourState {
  const TourMissing(this.message, {this.offline = false});

  final String message;
  final bool offline;
}

/// Fetches tours, keeps each one on the phone (museum basements rarely have signal), and
/// remembers which stops the traveller has seen.
class Tours {
  Tours._() {
    SessionManager.instance.onWipe('stories heard', () {
      for (final h in _heard.values) {
        h.value = const {};
      }
    });
  }

  static final instance = Tours._();

  static const _poll = Duration(seconds: 4);
  static const _patience = 45; // polls: three minutes

  Future<File> _file(int placeId) async => File('${(await getApplicationSupportDirectory()).path}/tours/$placeId.json');

  Future<Map<String, Object?>?> _saved(int placeId) async {
    try {
      final f = await _file(placeId);
      if (!f.existsSync()) return null;
      final j = jsonDecode(await f.readAsString());
      return j is Map ? j.cast<String, Object?>() : null;
    } catch (e) {
      debugPrint('[tour] saved copy unreadable: $e');
      return null;
    }
  }

  Future<void> _save(int placeId, Map<String, Object?> j) async {
    try {
      final f = await _file(placeId);
      await f.parent.create(recursive: true);
      await f.writeAsString(jsonEncode(j));
    } catch (e) {
      debugPrint('[tour] could not keep the tour: $e');
    }
  }

  /// The tour kept on the phone (opened before, or in the city guide's [pack]), without the network.
  Future<Tour?> onPhone(int placeId, {PackPlace? pack}) async =>
      Tour.fromJson((await _saved(placeId))?['tour']) ?? Tour.fromJson(pack?.tour);

  /// The tour as soon as the phone has one, then the server's; [pack] is the city guide's copy.
  Stream<TourState> load(int placeId, {PackPlace? pack, String? city, int? cityId}) async* {
    yield const TourLoading();
    TourPlace? place = pack == null ? null : TourPlace.ofPack(pack, city: city, cityId: cityId);
    var shown = false;
    final saved = await _saved(placeId);
    final savedTour = Tour.fromJson(saved?['tour']) ?? Tour.fromJson(pack?.tour);
    final savedPlace = TourPlace.fromJson(saved?['place']) ?? place;
    if (savedTour != null && savedPlace != null) {
      shown = true;
      yield TourReady(savedPlace, savedTour, saved: true);
    }
    for (var i = 0; i < _patience; i++) {
      Object? res;
      try {
        res = await ChatV2Api.instance.send('GET', '/v2/guide/tour/$placeId');
      } on ChatV2Exception catch (e) {
        if (!shown) yield TourMissing(e.message);
        return;
      } catch (e) {
        debugPrint('[tour] fetch failed: $e');
        if (!shown) {
          yield const TourMissing(
            'The tour needs the internet the first time. Open it once with signal and it stays on '
            'your phone.',
            offline: true,
          );
        }
        return;
      }
      if (res is! Map) return;
      final j = res.cast<String, Object?>();
      place = TourPlace.fromJson(j['place']) ?? place;
      if (j['building'] == true) {
        if (!shown) yield TourWriting(place);
        await Future<void>.delayed(_poll);
        continue;
      }
      final tour = Tour.fromJson(j['tour']);
      if (tour == null || place == null) {
        if (!shown) yield const TourMissing('Saarthi could not read this tour. Try again later.');
        return;
      }
      unawaited(_save(placeId, j));
      yield TourReady(place, tour);
      return;
    }
    if (!shown) yield const TourMissing('Saarthi is still writing this tour. Try again in a minute.');
  }

  /// Guide-worthy places within [radiusM] of a point, nearest first.
  Future<List<({int id, String name, String category, bool hasTour, int m})>> near(
    double lat,
    double lng, {
    int radiusM = 700,
  }) async {
    final res = await ChatV2Api.instance.send(
      'GET',
      '/v2/guide/near',
      query: {'lat': '$lat', 'lng': '$lng', 'radius_m': '$radiusM'},
    );
    return [
      for (final p in ((res as Map?)?['places'] as List?) ?? const [])
        if (p is Map && p['id'] is num)
          (
            id: (p['id'] as num).toInt(),
            name: '${p['name'] ?? ''}',
            category: '${p['category'] ?? ''}',
            hasTour: p['has_tour'] == true,
            m: (p['m'] as num?)?.toInt() ?? 0,
          ),
    ];
  }

  static const _seen = 'tour_seen_';
  final _heard = <String, ValueNotifier<Set<int>>>{};

  /// The stops of a tour or a walk that were heard or seen ([TourPlan.key]), kept on the phone.
  ValueNotifier<Set<int>> heard(String key) => _heard.putIfAbsent(key, () {
    final out = ValueNotifier<Set<int>>(const {});
    unawaited(() async {
      try {
        final kept = (await SharedPreferences.getInstance()).getStringList('$_seen$key');
        if (kept != null && kept.isNotEmpty) out.value = {...out.value, for (final s in kept) ?int.tryParse(s)};
      } catch (_) {}
    }());
    return out;
  });

  void setHeard(String key, Set<int> stops) {
    heard(key).value = stops;
    unawaited(() async {
      try {
        await (await SharedPreferences.getInstance()).setStringList('$_seen$key', [for (final s in stops) '$s']);
      } catch (_) {}
    }());
  }
}

/// Places Saarthi guides at (server kb/tour.py TOUR_KINDS).
const tourKinds = {
  'museum',
  'heritage',
  'religious',
  'sight',
  'viewpoint',
  'nature',
  'park',
  'zoo',
  'activity',
  'trek',
  'monument',
  'garden',
};
