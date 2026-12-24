// lib/features/map/place_info.dart
//
// What is known of a place: open now, stars, price, phone and page as Google Maps says at this moment, and what our own guide
// knows. Google's words are shown and forgotten; the guide on the phone answers without internet.
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/places/places_client.dart';
import '../ai/assistant/chat_v2_api.dart';
import '../guide/city_pack.dart';
import '../me/tastes.dart';
import '../trips/trip_next_up.dart';
import '../trips/trip_plan.dart';
import 'map_spot.dart';

@immutable
class PlaceInfo {
  const PlaceInfo({
    this.type,
    this.openNow,
    this.opens,
    this.closes,
    this.phone,
    this.website,
    this.price,
    this.rating,
    this.ratings,
    this.shut,
    this.fromGoogle = false,
    this.guide,
    this.cityId,
    this.minutes,
    this.photoIdea,
    this.likes,
  });

  /// The answer of `/v2/place`.
  factory PlaceInfo.fromJson(Map<String, Object?> j) {
    final g = (j['google'] as Map?)?.cast<String, Object?>(), ours = (j['guide'] as Map?)?.cast<String, Object?>();
    DateTime? time(Object? v) => v is String ? DateTime.tryParse(v) : null;
    return PlaceInfo(
      type: g?['type'] as String?,
      openNow: g?['open_now'] as bool?,
      opens: time(g?['opens']),
      closes: time(g?['closes']),
      phone: g?['phone'] as String?,
      website: g?['website'] as String?,
      price: (g?['price'] as num?)?.toInt(),
      rating: (g?['rating'] as num?)?.toDouble(),
      ratings: (g?['ratings'] as num?)?.toInt(),
      shut: g?['shut'] as String?,
      fromGoogle: g != null,
      guide: switch (ours?['place']) {
        final Map p => PackPlace.fromJson(p.cast<String, Object?>()),
        _ => null,
      },
      cityId: ((ours?['city'] as Map?)?['id'] as num?)?.toInt(),
      minutes: (ours?['minutes'] as num?)?.toInt(),
      photoIdea: ours?['photo'] as String?,
      likes: ours?['fits'] as String?,
    );
  }

  /// "Fort", "Coffee shop".
  final String? type;
  final bool? openNow;
  final DateTime? opens;
  final DateTime? closes;
  final String? phone;
  final String? website;

  /// 0 free, 1 cheap to 4 very expensive.
  final int? price;
  final double? rating;
  final int? ratings;

  /// "for good" or "for now" when it is closed for longer than a night.
  final String? shut;

  /// Google's words are in it: its name stands with them.
  final bool fromGoogle;
  final PackPlace? guide;
  final int? cityId;

  /// How long people stay, where the guide says so.
  final int? minutes;
  final String? photoIdea;

  /// "You like viewpoints", when it suits them.
  final String? likes;

  bool get isEmpty => !fromGoogle && guide == null;

  /// [later] says it anew; what it does not know stays.
  PlaceInfo and(PlaceInfo? later) => later == null
      ? this
      : PlaceInfo(
          type: later.type ?? type,
          openNow: later.fromGoogle ? later.openNow : openNow,
          opens: later.fromGoogle ? later.opens : opens,
          closes: later.fromGoogle ? later.closes : closes,
          phone: later.phone ?? phone,
          website: later.website ?? website,
          price: later.price ?? price,
          rating: later.rating ?? rating,
          ratings: later.ratings ?? ratings,
          shut: later.shut ?? shut,
          fromGoogle: later.fromGoogle || fromGoogle,
          guide: guide ?? later.guide,
          cityId: cityId ?? later.cityId,
          minutes: minutes ?? later.minutes,
          photoIdea: photoIdea ?? later.photoIdea,
          likes: later.likes ?? likes,
        );
}

/// Asks for [PlaceInfo]: the guides on this phone at once, the server next to it.
class PlaceInfos {
  PlaceInfos({Future<Object?> Function(Map<String, String> query)? server, PlacesClient? places})
    : _server = server ?? ((q) => ChatV2Api.instance.send('GET', '/v2/place', query: q)),
      _places = places ?? PlacesClient.shared;

  /// Replaced in tests.
  static PlaceInfos instance = PlaceInfos();

  final Future<Object?> Function(Map<String, String> query) _server;
  final PlacesClient _places;

  /// Of the last minutes only: whether it is open changes, and Google's words are not to be kept.
  static const _fresh = Duration(minutes: 10);
  final _seen = <String, ({PlaceInfo info, DateTime at})>{};

  /// What is known already, without waiting.
  PlaceInfo? known(MapSpot s) => switch (_seen[s.key]) {
    final k? when DateTime.now().difference(k.at) < _fresh => k.info,
    _ => null,
  };

  /// The guide on this phone.
  Future<PlaceInfo?> onPhone(MapSpot s) async {
    final lat = s.at.latitude, lng = s.at.longitude, name = plainName(s.name ?? '');
    try {
      for (final pack in await CityPacks.instance.onPhone()) {
        if (!pack.covers(lat, lng)) continue;
        for (final p in pack.places) {
          final (at, to) = (p.lat, p.lng);
          if (at == null || to == null) continue;
          if (p.id == s.placeId ||
              (s.googleId != null && p.googlePlaceId == s.googleId) ||
              (name.isNotEmpty && plainName(p.name) == name && distanceKm(lat, lng, at, to) < 0.5)) {
            final said = pack.factsAbout(p.id);
            return PlaceInfo(
              guide: p,
              cityId: pack.id,
              minutes: minutesOf(p.field('time_needed')),
              photoIdea: said.where((f) => f.topic == 'photography').firstOrNull?.text,
              likes: suitsThem(TasteStore.instance.now.value, p.serves, p.category).why,
            );
          }
        }
      }
    } catch (e) {
      debugPrint('[place] guides on the phone not read: ${e.runtimeType}');
    }
    return null;
  }

  /// Google and our guide by the server; null when neither can be asked.
  Future<PlaceInfo?> ask(MapSpot s) async {
    final name = s.name;
    if (name == null) return null;
    try {
      var id = s.googleId;
      if (id == null && !s.held) {
        // Asking for a number alone is free.
        id = await _places
            .idOf(name, lat: s.at.latitude, lng: s.at.longitude, withinM: 300)
            .timeout(const Duration(seconds: 4))
            .catchError((Object _) => null);
      }
      final got = await _server({
        'name': name,
        'lat': '${s.at.latitude}',
        'lng': '${s.at.longitude}',
        'gid': ?id,
        'place_id': ?s.placeId?.toString(),
      });
      if (got is! Map) return null;
      final info = PlaceInfo.fromJson(got.cast<String, Object?>());
      if (_seen.length > 60) _seen.remove(_seen.keys.first);
      _seen[s.key] = (info: info, at: DateTime.now());
      return info;
    } catch (e) {
      debugPrint('[place] not asked: ${e.runtimeType}');
      return null;
    }
  }
}

String plainName(String s) => s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');

/// "1-2 hours" is an hour and a half; the same as `minutes_of` on the server.
int? minutesOf(String? said) {
  final t = (said ?? '').toLowerCase();
  final m = RegExp(r'(\d+(?:\.\d+)?)\s*(?:(?:-|–|to|or)\s*(\d+(?:\.\d+)?)\s*)?(hours?|hrs?|minutes?|mins?)\b').firstMatch(t);
  if (m != null) {
    final a = double.parse(m[1]!), b = double.parse(m[2] ?? m[1]!);
    return ((a + b) / 2 * (m[3]!.startsWith('h') ? 60 : 1)).round();
  }
  if (RegExp('half[ -](?:a )?day').hasMatch(t)) return 240;
  if (RegExp('(?:full|whole)[ -]day').hasMatch(t)) return 360;
  return RegExp(r'\ban hour\b').hasMatch(t) ? 60 : null;
}

/// Whether a visit of [minutes] still goes into today: from when to when, or why not. Null when today is no day of the trip or the
/// place is too far for that to be a question. [wayMin]: how long it takes to get there.
({DateTime from, DateTime to})? roomToday(
  List<TripItem> items,
  DateTime now, {
  required int minutes,
  required int wayMin,
  DateTime? opens,
  DateTime? closes,
}) {
  const between = Duration(minutes: 15);
  final today = DateTime(now.year, now.month, now.day), last = today.add(const Duration(hours: 21));
  var from = now.add(Duration(minutes: wayMin));
  if (opens != null && opens.isAfter(from)) from = opens;
  from = DateTime(from.year, from.month, from.day, from.hour, (from.minute / 5).ceil() * 5);
  final busy = [
    for (final it in items)
      if (it.mark == null && it.kind != ItemKind.stay && hasClock(it.start))
        if ((tripTime(it.start), itemEnd(it)) case (final a?, final b?) when b.isAfter(now) && a.isBefore(last)) (a, b),
  ]..sort((x, y) => x.$1.compareTo(y.$1));
  for (final (a, b) in busy) {
    if (!from.add(Duration(minutes: minutes)).isAfter(a.subtract(between))) break;
    if (b.add(between).isAfter(from)) from = b.add(between);
  }
  final to = from.add(Duration(minutes: minutes));
  if (to.isAfter(last) || (closes != null && to.isAfter(closes) && closes.isAfter(now))) return null;
  return (from: from, to: to);
}

/// The nights to look for a room: the first ones of the trip in this town that have none yet, else tonight.
({DateTime from, DateTime to}) nightsFor(List<TripItem> items, String? city, DateTime now) {
  final today = DateTime(now.year, now.month, now.day), town = plainName(city ?? '');
  DateTime next(DateTime d) => DateTime(d.year, d.month, d.day + 1);
  final days = <DateTime>{}, slept = <DateTime>{};
  DateTime? end;
  for (final it in items) {
    final a = tripDay(it.start) ?? tripDay(it.end), b = tripDay(it.end) ?? a;
    if (a == null || b == null) continue;
    if (end == null || b.isAfter(end)) end = b;
    if (it.kind == ItemKind.stay) {
      for (var d = a; d.isBefore(b); d = next(d)) {
        slept.add(d);
      }
    } else if (town.isNotEmpty && plainName(it.spot?.city ?? '') == town) {
      days.add(b);
    }
  }
  final free = [
    for (final d in days)
      if (!d.isBefore(today) && !slept.contains(d) && end != null && d.isBefore(end)) d,
  ]..sort();
  if (free.isEmpty) return (from: today, to: next(today));
  var to = next(free.first);
  while (free.contains(to)) {
    to = next(to);
  }
  return (from: free.first, to: to);
}

/// The booking site's own search page with the town or the house and the nights filled in. Nothing about the traveller goes along.
Uri roomsPage(String where, DateTime from, DateTime to) =>
    Uri.https('www.booking.com', '/searchresults.html', {'ss': where, 'checkin': wireDay(from), 'checkout': wireDay(to)});
