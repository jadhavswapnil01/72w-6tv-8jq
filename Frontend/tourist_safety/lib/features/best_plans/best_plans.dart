// lib/features/best_plans/best_plans.dart
//
// Ready trip plans of a town (`/v2/plans`, server intel/plans/{best,shelf}.py): the list, one plan worked out for a day, the tours and cars
// that arrange it, and a poster read from a photo.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:intl/intl.dart' show NumberFormat;

import '../../core/places/free_picture.dart';
import '../../core/places/place_photos.dart' show PhotoPlace;
import '../../services/api_service.dart';
import '../ai/assistant/chat_v2_api.dart';
import '../ai/assistant/photo_picker.dart' show imageMime;
import '../plans/day_plan.dart' show DayCard;
import '../trips/trip_plan.dart' show tripDay, wireDay;

List<Map<String, Object?>> _maps(Object? v) => [for (final x in (v is List ? v : const []).whereType<Map>()) x.cast<String, Object?>()];
Map<String, Object?>? _map(Object? v) => v is Map ? v.cast<String, Object?>() : null;
String? _text(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;

/// "₹3,500".
String money(num rupees) => '₹${NumberFormat.decimalPattern('en_IN').format(rupees)}';

/// A place of a plan, as its picture and its sign.
@immutable
class PlanPlace {
  const PlanPlace({required this.name, this.id, this.category = 'sight', this.picture, this.lat, this.lng});

  factory PlanPlace.fromJson(Map<String, Object?> j) => PlanPlace(
    id: (j['place_id'] as num?)?.toInt(),
    name: '${j['name'] ?? ''}',
    category: _text(j['category']) ?? 'sight',
    picture: FreePicture.from(j['picture']),
    lat: (j['lat'] as num?)?.toDouble(),
    lng: (j['lng'] as num?)?.toDouble(),
  );

  final int? id;
  final String name, category;
  final FreePicture? picture;
  final double? lat, lng;

  /// On our map, or on the map at least.
  bool get known => id != null || lat != null && lng != null;

  PhotoPlace get photos => (googleId: null, name: name, lat: lat, lng: lng);
}

enum Verdict { good, betterOn, avoid }

/// Whether a day is right for a plan, and why in a line.
@immutable
class PlanVerdict {
  const PlanVerdict(this.verdict, this.text, {this.icon, this.day});

  static PlanVerdict? from(Object? raw) {
    final j = _map(raw), text = _text(j?['text']);
    if (j == null || text == null) return null;
    return PlanVerdict(
      switch (j['verdict']) {
        'avoid' => Verdict.avoid,
        'better_on' => Verdict.betterOn,
        _ => Verdict.good,
      },
      text,
      icon: _text(j['icon']),
      day: tripDay(j['date'] as String?),
    );
  }

  final Verdict verdict;
  final String text;
  final String? icon;

  /// The day it speaks of: the better one, when another is better.
  final DateTime? day;
}

@immutable
class OfferPrice {
  const OfferPrice(this.amount, this.per, {this.top, this.car, this.seats, this.seenOn});

  static OfferPrice? from(Object? raw) {
    final j = _map(raw), amount = j?['amount'];
    if (j == null || amount is! num) return null;
    return OfferPrice(
      amount,
      _text(j['per']) ?? 'person',
      top: j['top'] as num?,
      car: _text(j['car']),
      seats: (j['seats'] as num?)?.toInt(),
      seenOn: tripDay(j['seen_on'] as String?),
    );
  }

  final num amount;

  /// person | car | group
  final String per;
  final num? top;
  final String? car;
  final int? seats;
  final DateTime? seenOn;

  /// "₹1,000", "₹3,500 to 4,500".
  String get text => top == null || top! <= amount ? money(amount) : '${money(amount)} to ${money(top!).substring(1)}';

  String get unit => switch (per) {
    'person' => 'per person',
    'car' => 'for the car',
    _ => 'for the group',
  };

  /// What it comes to for so many people: "₹4,000 for 4", "₹875 each for 4", "2 cars, ₹1,400 each for 5".
  String? share(int people) {
    if (per == 'person') return people == 1 ? null : '${money(amount * people)} for $people';
    final cars = per == 'car' && seats != null && seats! > 0 ? (people / seats!).ceil() : 1;
    if (people == 1) return null;
    final each = '${money((amount * cars / people).round())} each for $people';
    return cars > 1 ? '$cars cars, $each' : each;
  }
}

/// A tour or a car by the day that somebody sells, as it was read on their page or a poster.
@immutable
class TourOffer {
  const TourOffer({
    required this.id,
    required this.title,
    this.how = 'tour',
    this.stops = const [],
    this.days = 1,
    this.prices = const [],
    this.includes = const [],
    this.excludes = const [],
    this.starts,
    this.site,
    this.url,
    this.by,
    this.government = false,
    this.phone,
    this.whatsapp,
    this.seenOn,
    this.covers = 0,
  });

  factory TourOffer.fromJson(Map<String, Object?> j, {Map<String, Object?>? contact, String? seenOn}) {
    final c = _map(j['contact']) ?? contact ?? const {};
    List<String> words(Object? v) => [for (final x in v is List ? v : const []) ?_text(x)];
    return TourOffer(
      id: '${j['id'] ?? j['title']}',
      title: '${j['title'] ?? 'Tour'}',
      how: _text(j['how']) ?? 'tour',
      stops: [for (final s in _maps(j['stops'])) PlanPlace.fromJson(s)],
      days: (j['days'] as num?) ?? 1,
      prices: [for (final p in _maps(j['prices'])) ?OfferPrice.from(p)],
      includes: words(j['includes']),
      excludes: words(j['excludes']),
      starts: _text(j['starts']),
      site: _text(j['site']),
      url: _text(j['url']) ?? _text(c['url']),
      by: _text(c['name']),
      government: (j['kind'] ?? c['kind']) == 'government',
      phone: _text(c['phone']),
      whatsapp: _text(c['whatsapp']),
      seenOn: tripDay((j['seen_on'] ?? seenOn) as String?),
      covers: (j['covers'] as num?)?.toInt() ?? 0,
    );
  }

  final String id, title;

  /// bus | car | jeep | auto | walk | boat | train | tour
  final String how;
  final List<PlanPlace> stops;
  final num days;
  final List<OfferPrice> prices;
  final List<String> includes, excludes;
  final String? starts, site, url, by, phone, whatsapp;
  final bool government;
  final DateTime? seenOn;

  /// How many places of the plan it goes to.
  final int covers;

  /// Its places that are on our map: enough of them, and the same day can be done alone.
  List<PlanPlace> get known => [
    for (final s in stops)
      if (s.known) s,
  ];
}

@immutable
class ReadyPlan {
  const ReadyPlan({
    required this.id,
    required this.title,
    this.icon,
    this.stops = const [],
    this.places = 0,
    this.start,
    this.end,
    this.km,
    this.from,
    this.verdict,
    this.why,
  });

  factory ReadyPlan.fromJson(Map<String, Object?> j) {
    final stops = [for (final s in _maps(j['stops'])) PlanPlace.fromJson(s)];
    return ReadyPlan(
      id: (j['id'] as num?)?.toInt() ?? 0,
      title: '${j['title'] ?? 'Trip plan'}',
      icon: _text(j['icon']),
      stops: stops,
      places: (j['places'] as num?)?.toInt() ?? stops.length,
      start: _text(j['start']),
      end: _text(j['end']),
      km: j['km'] as num?,
      from: OfferPrice.from(j['from']),
      verdict: PlanVerdict.from(j['verdict']),
      why: _text(j['why']),
    );
  }

  final int id;
  final String title;
  final String? icon, start, end, why;
  final List<PlanPlace> stops;
  final int places;
  final num? km;

  /// The cheapest way that is sold.
  final OfferPrice? from;
  final PlanVerdict? verdict;
}

typedef PlanTown = ({int? id, String name});

@immutable
class TownPlans {
  const TownPlans({this.town, this.plans = const [], this.offers = const [], this.holiday});

  factory TownPlans.fromJson(Map<String, Object?> j) {
    final c = _map(j['city']), name = _text(c?['name']);
    return TownPlans(
      town: name == null ? null : (id: (c!['id'] as num?)?.toInt(), name: name),
      plans: [for (final p in _maps(j['plans'])) ReadyPlan.fromJson(p)],
      offers: [for (final o in _maps(j['offers'])) TourOffer.fromJson(o)],
      holiday: PlanVerdict.from(j['holiday']),
    );
  }

  final PlanTown? town;
  final List<ReadyPlan> plans;
  final List<TourOffer> offers;
  final PlanVerdict? holiday;
}

/// One day of the week around a plan.
@immutable
class DayLook {
  const DayLook(this.day, {this.icon, this.rain, this.closed = const [], this.holiday, this.avoid = false});

  static DayLook? from(Map<String, Object?> j) {
    final day = tripDay(j['date'] as String?);
    return day == null
        ? null
        : DayLook(
            day,
            icon: _text(j['icon']),
            rain: (j['rain_pct'] as num?)?.toInt(),
            closed: [for (final c in j['closed'] is List ? j['closed']! as List : const []) '$c'],
            holiday: _text(j['holiday']),
            avoid: j['avoid'] == true,
          );
  }

  final DateTime day;
  final String? icon, holiday;
  final int? rain;
  final List<String> closed;
  final bool avoid;

  bool get wet => (rain ?? 0) >= 50;
}

/// A plan worked out for a day.
@immutable
class PlanForDay {
  const PlanForDay({this.town, this.title, this.card, this.none, this.verdict, this.week = const [], this.offers = const []});

  factory PlanForDay.fromJson(Map<String, Object?> j) {
    final plan = _map(j['plan']), city = _map(plan?['city']), notes = j['notes'] is List ? j['notes']! as List : const [];
    return PlanForDay(
      title: _text(plan?['title']),
      town: _text(city?['name']) == null ? null : (id: (city!['id'] as num?)?.toInt(), name: '${city['name']}'),
      card: _map(j['card']),
      none: j['card'] != null ? null : (notes.isEmpty ? 'No day came together from this plan.' : '${notes.first}'),
      verdict: PlanVerdict.from(j['verdict']),
      week: [for (final d in _maps(j['week'])) ?DayLook.from(d)],
      offers: [for (final o in _maps(j['offers'])) TourOffer.fromJson(o)],
    );
  }

  final PlanTown? town;
  final String? title;
  final DayCard? card;

  /// Why there is no card.
  final String? none;
  final PlanVerdict? verdict;
  final List<DayLook> week;
  final List<TourOffer> offers;
}

enum PlanLength {
  half('Half a day'),
  day('One day'),
  two('Two days');

  const PlanLength(this.label);

  final String label;
}

enum PlanFor {
  everyone('Everyone'),
  parents('Parents'),
  children('Children');

  const PlanFor(this.label);

  final String label;
}

/// A poster that was read. [id] shares it.
typedef PosterRead = ({String? id, PlanTown? town, List<TourOffer> offers});

class BestPlansApi {
  BestPlansApi({ChatV2Api? chat}) : _chat = chat ?? ChatV2Api.instance;

  static BestPlansApi instance = BestPlansApi();
  static const _keep = Duration(minutes: 10);

  final ChatV2Api _chat;
  final _lists = <String, (DateTime, TownPlans)>{};

  Future<TownPlans> list({PlanTown? town, (double, double)? at, bool fresh = false}) async {
    final key = town == null ? 'here' : '${town.id ?? town.name}';
    if (_lists[key] case (final kept, final list) when !fresh && DateTime.now().difference(kept) < _keep) return list;
    final got = await _chat.send(
      'GET',
      '/v2/plans',
      query: {
        if (town?.id case final id?) 'city_id': '$id' else if (town != null) 'city': town.name,
        if (at case (final lat, final lng)) ...{'lat': lat.toStringAsFixed(3), 'lng': lng.toStringAsFixed(3)},
      },
    );
    final list = TownPlans.fromJson(_map(got) ?? const {});
    if (list.plans.isNotEmpty) _lists[key] = (DateTime.now(), list);
    return list;
  }

  Future<PlanForDay> one(int id, {DateTime? day, PlanLength length = PlanLength.day, PlanFor whom = PlanFor.everyone, (double, double)? at}) async {
    final got = await _chat.send(
      'GET',
      '/v2/plans/$id',
      query: {
        if (day != null) 'date': wireDay(day),
        'length': length.name,
        'whom': whom.name,
        if (at case (final lat, final lng)) ...{'lat': lat.toStringAsFixed(4), 'lng': lng.toStringAsFixed(4)},
      },
    );
    return PlanForDay.fromJson(_map(got) ?? const {});
  }

  /// A day of their own past these places, in the order that is best.
  Future<PlanForDay> of(List<PlanPlace> stops, PlanTown town, DateTime day, {PlanFor whom = PlanFor.everyone}) async {
    final got = _map(
      await _chat.send(
        'POST',
        '/v2/plan/day',
        body: {
          'date': wireDay(day),
          'city_id': ?town.id,
          'city': town.name,
          // A tour goes to ten places in a day: with the usual time at each of them half would not fit.
          if (whom != PlanFor.everyone) 'pace': 'easy' else if (stops.length > 5) 'pace': 'full',
          'stops': [
            for (final s in stops.take(12))
              if (s.id != null) {'key': 'p${s.id}', 'name': s.name}
              else if (s.known) {'key': 'n:${s.name}', 'name': s.name, 'lat': s.lat, 'lng': s.lng},
          ],
        },
      ),
    );
    return PlanForDay.fromJson({
      ...?got,
      'plan': {
        'city': {'id': town.id, 'name': town.name},
      },
    });
  }

  Future<void> wrong(TourOffer offer, String what) => _chat.send('POST', '/v2/plans/offers/${offer.id}/wrong', body: {'what': what});

  Future<PosterRead> poster(Uint8List photo, {PlanTown? town, (double, double)? at}) async {
    final api = ApiService();
    final base = api.baseUrl.replaceFirst(RegExp(r'/api/?$'), '').replaceFirst(RegExp(r'/$'), '');
    final req = http.MultipartRequest('POST', Uri.parse('$base/v2/plans/poster'))..headers.addAll(await api.getHeaders(includeAuth: true));
    req.headers.remove('Content-Type');
    if (town?.id case final id?) req.fields['city_id'] = '$id';
    if (at case (final lat, final lng)) {
      req.fields['lat'] = lat.toStringAsFixed(4);
      req.fields['lng'] = lng.toStringAsFixed(4);
    }
    final mime = imageMime(photo).split('/');
    req.files.add(http.MultipartFile.fromBytes('files', photo, filename: 'poster.${mime.last}', contentType: MediaType(mime.first, mime.last)));
    final res = await http.Response.fromStream(await req.send().timeout(const Duration(seconds: 90)));
    Object? body;
    try {
      body = res.body.isEmpty ? null : jsonDecode(res.body);
    } on FormatException {
      body = null;
    }
    final j = _map(body) ?? const <String, Object?>{};
    if (res.statusCode >= 400) throw ChatV2Exception(_text(j['detail']) ?? 'Saarthi could not read this photo.', status: res.statusCode);
    final city = _map(j['city']), contact = _map(j['contact']);
    return (
      id: _text(j['id']),
      town: _text(city?['name']) == null ? null : (id: (city!['id'] as num?)?.toInt(), name: '${city['name']}'),
      offers: [for (final o in _maps(j['offers'])) TourOffer.fromJson(o, contact: contact, seenOn: j['seen_on'] as String?)],
    );
  }

  Future<void> sharePoster(String id) => _chat.send('POST', '/v2/plans/poster/$id/share');

  @visibleForTesting
  void forget() => _lists.clear();
}
