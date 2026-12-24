import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../core/places/free_picture.dart';
import '../../core/places/place_photos.dart' show PhotoPlace;
import '../ai/rag/city_guides.dart';
import '../ai/rag/city_guides_service.dart';

/// One city's offline pack (`/v2/cities/{id}/kb/pack`): guide sections, places with cards, the
/// services a traveller may need in a hurry, and the facts behind every line with their sources.
@immutable
class CityPack {
  const CityPack({
    required this.id,
    required this.name,
    required this.version,
    this.state,
    this.lat,
    this.lng,
    this.bbox,
    this.aliases = const [],
    this.generatedAt,
    this.sections = const [],
    this.places = const [],
    this.services = const [],
    this.facts = const {},
    this.attribution = const [],
    this.arrival,
    this.essentials = const [],
    this.official,
    this.walks = const [],
  });

  factory CityPack.fromJson(Map<String, Object?> j) {
    final city = (j['city'] as Map?)?.cast<String, Object?>() ?? const {};
    final box = city['bbox'];
    return CityPack(
      id: (city['id'] as num?)?.toInt() ?? 0,
      name: '${city['name'] ?? 'City'}',
      state: city['state'] as String?,
      official: city['official'] as String?,
      lat: (city['lat'] as num?)?.toDouble(),
      lng: (city['lng'] as num?)?.toDouble(),
      bbox: box is List && box.length == 4 ? [for (final v in box) (v as num).toDouble()] : null,
      aliases: [for (final a in (city['aliases'] as List?) ?? const []) '$a'],
      version: (j['version'] as num?)?.toInt() ?? 1,
      generatedAt: DateTime.tryParse('${j['generated_at'] ?? ''}'),
      sections: _each(j['sections'], (s) => '${s['body'] ?? ''}'.trim().isEmpty ? null : GuideSectionData.fromJson(s)),
      places: _each(j['places'], PackPlace.fromJson),
      walks: _each(j['walks'], PackWalk.fromJson),
      services: _each(j['services'], (p) => p['lat'] is num && p['lng'] is num ? PackService.fromJson(p) : null),
      facts: {for (final f in _each(j['facts'], PackFact.fromJson)) f.id: f},
      attribution: [for (final a in (j['attribution'] as List?) ?? const []) '$a'],
      arrival: _each([j['arrival']], ArrivalBrief.fromJson).firstOrNull,
      essentials: _each(
        switch (j['essentials']) {
          final Map m => m['groups'],
          _ => null,
        },
        (g) => switch (EssentialsGroup.fromJson(g)) {
          final e when !e.isEmpty => e,
          _ => null,
        },
      ),
    );
  }

  final int id;
  final String name;
  final String? state;
  final double? lat;
  final double? lng;

  /// South, west, north, east.
  final List<double>? bbox;
  final List<String> aliases;
  final int version;
  final DateTime? generatedAt;
  final List<GuideSectionData> sections;

  /// Sights, food, shopping and activities, most visited first.
  final List<PackPlace> places;

  /// Sights that lie close together, in the order one walks past them.
  final List<PackWalk> walks;
  final List<PackService> services;
  final Map<int, PackFact> facts;
  final List<String> attribution;

  /// What a traveller needs in the first hour here (null in packs made before briefs existed).
  final ArrivalBrief? arrival;

  /// When to go, money, phone, health, rules and permits: tiles and key points.
  final List<EssentialsGroup> essentials;

  /// The page of the tourism ministry about the town.
  final String? official;

  /// Whether ([lat], [lng]) is in or near the city (within [marginKm] of its box, or of its centre
  /// when it has no box).
  bool covers(double lat, double lng, {double marginKm = 15}) {
    final b = bbox;
    if (b != null) {
      final dLat = marginKm / 111.0;
      final dLng = marginKm / (111.0 * math.max(0.2, math.cos(lat * math.pi / 180)));
      return lat >= b[0] - dLat && lat <= b[2] + dLat && lng >= b[1] - dLng && lng <= b[3] + dLng;
    }
    final c = (this.lat, this.lng);
    if (c case (final a?, final o?)) return distanceKm(lat, lng, a, o) <= marginKm + 10;
    return false;
  }

  /// The facts about [place], most trusted first.
  List<PackFact> factsAbout(int placeId) =>
      facts.values.where((f) => f.placeId == placeId).toList()..sort((a, b) => b.confidence.compareTo(a.confidence));

  /// Whether there is something to read: a pack may hold only the services nearby while its guide is being made.
  bool get hasGuide => sections.isNotEmpty || places.isNotEmpty;

  static Iterable<Map<String, Object?>> _maps(Object? v) =>
      (v is List ? v : const []).whereType<Map>().map((m) => m.cast<String, Object?>());

  /// Each item read on its own: one that cannot be read is left out, the guide stays.
  static List<T> _each<T extends Object>(Object? v, T? Function(Map<String, Object?> m) read) {
    final out = <T>[];
    var bad = 0;
    for (final m in _maps(v)) {
      try {
        if (read(m) case final x?) out.add(x);
      } catch (_) {
        bad++;
      }
    }
    if (bad > 0) debugPrint('[guides] $bad ${T}s could not be read and were left out');
    return out;
  }
}

@immutable
/// What a traveller needs in the first hour in a city, written from the city's facts: the first steps
/// from the station or bus stand, typical fares, what newcomers fall for, money and phone.
@immutable
class ArrivalBrief {
  const ArrivalBrief({
    this.headline = '',
    this.firstSteps = const [],
    this.fares = const [],
    this.watchOut = const [],
    this.goodToKnow = const [],
  });

  factory ArrivalBrief.fromJson(Map<String, Object?> j) {
    List<GuidePoint> points(Object? v) => [
      for (final p in CityPack._maps(v))
        if (cleanGuideText('${p['text'] ?? ''}') case final t when t.isNotEmpty)
          GuidePoint('${p['icon'] ?? 'info'}', t),
    ];
    return ArrivalBrief(
      headline: cleanGuideText('${j['headline'] ?? ''}'),
      firstSteps: points(j['first_steps']),
      fares: [
        for (final f in CityPack._maps(j['fares']))
          if ('${f['label'] ?? ''}'.trim().isNotEmpty && '${f['value'] ?? ''}'.trim().isNotEmpty)
            FareTile('${f['icon'] ?? 'currency_rupee'}', '${f['label']}'.trim(), '${f['value']}'.trim()),
      ],
      watchOut: points(j['watch_out']),
      goodToKnow: points(j['good_to_know']),
    );
  }

  /// One line to lead with; may be empty.
  final String headline;
  final List<GuidePoint> firstSteps;
  final List<FareTile> fares;
  final List<GuidePoint> watchOut;
  final List<GuidePoint> goodToKnow;

  bool get isEmpty => firstSteps.isEmpty && fares.isEmpty && watchOut.isEmpty && goodToKnow.isEmpty;
}

/// One essentials card: a few values as tiles and a few key points; official rules carry their source.
@immutable
class EssentialsGroup {
  const EssentialsGroup({
    required this.key,
    required this.title,
    required this.icon,
    this.tiles = const [],
    this.points = const [],
  });

  factory EssentialsGroup.fromJson(Map<String, Object?> j) => EssentialsGroup(
    key: '${j['key'] ?? ''}',
    title: '${j['title'] ?? ''}',
    icon: '${j['icon'] ?? 'info'}',
    tiles: [
      for (final t in CityPack._maps(j['tiles']))
        if ('${t['label'] ?? ''}'.trim().isNotEmpty && '${t['value'] ?? ''}'.trim().isNotEmpty)
          FareTile('${t['icon'] ?? 'info'}', '${t['label']}'.trim(), '${t['value']}'.trim()),
    ],
    points: [
      for (final p in CityPack._maps(j['points']))
        if (cleanGuideText('${p['text'] ?? ''}') case final t when t.isNotEmpty)
          EssentialPoint(
            '${p['icon'] ?? 'info'}',
            t,
            official: p['official'] == true,
            source: p['source'] as String?,
            url: p['url'] as String?,
          ),
    ],
  );

  final String key;
  final String title;
  final String icon;
  final List<FareTile> tiles;
  final List<EssentialPoint> points;

  bool get isEmpty => tiles.isEmpty && points.isEmpty;
}

@immutable
class EssentialPoint extends GuidePoint {
  const EssentialPoint(super.icon, super.text, {this.official = false, this.source, this.url});

  /// From an official rule (a permit, a pass, a ban), not from travellers' sources.
  final bool official;
  final String? source;
  final String? url;
}

/// A typical price or time as a tile ("Auto, bus stand to town" / "₹80 to 120").
@immutable
class FareTile {
  const FareTile(this.icon, this.label, this.value);

  final String icon;
  final String label;
  final String value;
}

/// One thing to take in at a glance: an icon name (chat_cards.dart cardIcon) and a short line.
@immutable
class GuidePoint {
  const GuidePoint(this.icon, this.text);

  final String icon;
  final String text;
}

@immutable
class GuideSectionData {
  const GuideSectionData({
    required this.slug,
    required this.title,
    required this.icon,
    required this.paragraphs,
    this.points = const [],
    this.factIds = const [],
    this.from,
  });

  factory GuideSectionData.fromJson(Map<String, Object?> j) {
    final icon = '${j['icon'] ?? 'info'}';
    final paragraphs = [
      for (final p in '${j['body'] ?? ''}'.split(RegExp(r'\n\s*\n')))
        if (p.trim().isNotEmpty) p.trim(),
    ];
    final points = [
      for (final p in (j['points'] as List? ?? const []).whereType<Map>())
        if ('${p['text'] ?? ''}'.trim().isNotEmpty) GuidePoint('${p['icon'] ?? icon}', '${p['text']}'.trim()),
    ];
    return GuideSectionData(
      slug: '${j['slug'] ?? ''}',
      title: '${j['title'] ?? ''}',
      icon: icon,
      paragraphs: paragraphs,
      // Guides written before key points existed: the first clear sentences, each with a fitting icon.
      points: points.isNotEmpty ? points : derivePoints(paragraphs, icon),
      factIds: [for (final i in (j['fact_ids'] as List?) ?? const []) (i as num).toInt()],
      from: GuideSource.from(j['from']),
    );
  }

  final String slug;
  final String title;

  /// A Material icon name.
  final String icon;
  final List<String> paragraphs;

  /// What to show first; [paragraphs] are the "Read more".
  final List<GuidePoint> points;
  final List<int> factIds;

  /// Whose words these are while nothing was written from facts yet.
  final GuideSource? from;
}

/// Where the first words of a new guide come from, to be named beside them.
@immutable
class GuideSource {
  const GuideSource(this.label, this.url, [this.licence]);

  static GuideSource? from(Object? j) => switch (j) {
    {'label': final String label, 'url': final String url} => GuideSource(label, url, j['licence'] as String?),
    _ => null,
  };

  final String label;
  final String url;
  final String? licence;
}

/// Guide text with the bookkeeping taken out ("(seen Dec 2026)", "Source: ...").
String cleanGuideText(String t) => t
    .replaceAll(RegExp(r'\s*\((?:seen|about|\d+ sources|sources disagree)[^)]*\)'), '')
    .replaceAll(RegExp(r'\s*Source:[^.\n]*\.?'), '')
    .replaceAll(RegExp(r'[ \t]+'), ' ')
    .trim();

/// Up to 4 short sentences from [paragraphs] as key points.
List<GuidePoint> derivePoints(List<String> paragraphs, String fallbackIcon) {
  final out = <GuidePoint>[];
  for (final p in paragraphs) {
    for (final raw in cleanGuideText(p).split(RegExp(r'(?<=[.!?])\s+'))) {
      final t = raw.trim().replaceFirst(RegExp(r'\.+$'), '');
      if (t.length < 15 || t.length > 90) continue;
      // A fragment cut out of a longer sentence ("the Tamil Nadu route) is ...") reads badly alone.
      if (!RegExp(r'^[A-Z0-9₹"]').hasMatch(t) || '('.allMatches(t).length != ')'.allMatches(t).length) {
        continue;
      }
      // It leans on the sentence before it.
      if (RegExp(
        r'^(Also|And|But|So|Or|It|Its|They|These|Those|This|That|Then|Once|However|Besides|Here|There)\b',
      ).hasMatch(t)) {
        continue;
      }
      out.add(GuidePoint(pointIcon(t, fallbackIcon), t));
      if (out.length == 4) return out;
    }
  }
  // One stray sentence is not a summary: show the text itself then.
  return out.length >= 2 ? out : const [];
}

/// A travel-guide listing ("Doddabetta Peak; hours: 8am - 5pm; price: Tickets: ₹6") split into its parts,
/// keyed by the lower-case label ("hours", "price", "content"); the part with no label is "name".
Map<String, String> listingParts(String text) {
  final out = <String, String>{};
  for (final part in text.split(RegExp(r';\s*'))) {
    final m = RegExp(r'^\s*([A-Za-z ]{2,20}):\s*(.+)$').firstMatch(part);
    if (m == null) {
      out.putIfAbsent('name', () => part.trim());
    } else {
      var v = cleanGuideText(m.group(2)!).replaceFirst(RegExp(r'\.$'), '');
      if (v.startsWith('(') && v.endsWith(')')) v = v.substring(1, v.length - 1);
      out[m.group(1)!.trim().toLowerCase()] = v
          .replaceFirst(RegExp(r'^(Timings|Tickets|Price):\s*', caseSensitive: false), '')
          .trim();
    }
  }
  return out;
}

/// An icon for a line of guide text, from what it talks about.
String pointIcon(String text, String fallback) {
  final t = text.toLowerCase();
  bool has(String pattern) => RegExp(pattern).hasMatch(t);
  if (has(r'₹|\brs\.?\s?\d|price|ticket|\bfees?\b|\bcosts?\b|cheap|expensive')) return 'currency_rupee';
  if (has(r'scam|theft|pickpocket|unsafe|avoid|careful|beware|cheat')) return 'gpp_maybe';
  if (has(r'hospital|doctor|clinic|medic|health|altitude sickness')) return 'medical_services';
  if (has(r'\btrain|railway|(?<!hill )(?<!police )station')) return 'train';
  if (has(r'\bbus|taxi|auto|cab|drive|road|car\b|parking')) return 'directions_bus';
  if (has(r'walk|trek|hike|climb|on foot')) return 'directions_walk';
  if (has(r'\brain|monsoon|wet')) return 'rainy';
  if (has(r'cold|winter|°c|temperature|weather|warm|sunny|climate')) return 'partly_cloudy_day';
  if (has(r'\d\s?(am|pm)\b|hour|open|closed|timing')) return 'schedule';
  if (has(r'food|eat|restaurant|dish|tea\b|coffee|chocolate|breakfast|lunch|dinner')) return 'restaurant';
  if (has(r'temple|church|mosque|shrine|cathedral')) return 'temple_hindu';
  if (has(r'shop|market|bazaar|buy|souvenir')) return 'shopping_bag';
  if (has(
    r'festival|season|month|january|february|march|april|may\b|june|july|august|september|october|november|december',
  )) {
    return 'event';
  }
  if (has(r'peak|hill|lake|view|garden|falls|forest|valley|mountain')) return 'landscape';
  if (has(r'\batm|cash|upi|card payment')) return 'local_atm';
  if (has(r'wi-?fi|network|sim\b|signal')) return 'wifi';
  if (has(r'dress|wear|cloth|cover')) return 'checkroom';
  if (has(r'photo|camera')) return 'photo_camera';
  if (has(r'night|evening|dark')) return 'nights_stay';
  return fallback;
}

@immutable
class PackPlace {
  const PackPlace({
    required this.id,
    required this.name,
    required this.category,
    this.lat,
    this.lng,
    this.summary,
    this.card = const {},
    this.googlePlaceId,
    this.hours,
    this.tour,
    this.picture,
    this.from,
    this.official,
    this.box,
    this.serves = const [],
  });

  factory PackPlace.fromJson(Map<String, Object?> j) => PackPlace(
    id: (j['id'] as num).toInt(),
    name: '${j['name'] ?? ''}',
    category: '${j['category'] ?? 'sight'}',
    lat: (j['lat'] as num?)?.toDouble(),
    lng: (j['lng'] as num?)?.toDouble(),
    summary: j['summary'] as String?,
    card: (j['card'] as Map?)?.cast<String, Object?>() ?? const {},
    googlePlaceId: j['google_place_id'] as String?,
    hours: j['hours_osm'] as String?,
    tour: (j['tour'] as Map?)?.cast<String, Object?>(),
    picture: FreePicture.from(j['picture']),
    from: GuideSource.from(j['from']),
    official: j['official'] as String?,
    serves: [for (final v in j['for'] as List? ?? const []) '$v'],
    box: switch (j['box']) {
      final List b when b.length == 4 && b.every((v) => v is num) => [for (final v in b) (v as num).toDouble()],
      _ => null,
    },
  );

  final int id;
  final String name;
  final String category;
  final double? lat;
  final double? lng;
  final String? summary;

  /// summary, highlights, tickets, hours, time_needed, best_time, how_to_reach, tips, warnings.
  final Map<String, Object?> card;
  final String? googlePlaceId;

  /// Opening hours as OpenStreetMap writes them, when the card has none.
  final String? hours;

  /// The guided tour written for this place (server kb/tour.py), so the guide works offline.
  final Map<String, Object?>? tour;
  final FreePicture? picture;

  /// Whose words [summary] is, when it was not written from facts.
  final GuideSource? from;

  /// The page of the tourism ministry about it.
  final String? official;

  /// South, west, north, east of a sight larger than a house.
  final List<double>? box;

  /// What people go there for, the main thing first (ids of the tastes in features/me/tastes.dart).
  final List<String> serves;

  String? get about {
    final s = card['summary'] ?? summary;
    if (s is! String) return null;
    final t = cleanGuideText(s);
    return t.isEmpty ? null : t;
  }

  String? field(String key) {
    final v = card[key];
    return v is String && v.trim().isNotEmpty ? v.trim() : null;
  }

  List<String> list(String key) => [
    for (final v in (card[key] as List?) ?? const [])
      if ('$v'.trim().isNotEmpty) '$v'.trim(),
  ];

  String get categoryLabel => placeCategoryLabel(category);

  /// How Google's photos of it are found.
  PhotoPlace get photos => (googleId: googlePlaceId, name: name, lat: lat, lng: lng);
}

/// A walk past some sights, with a story at each.
@immutable
class PackWalk {
  const PackWalk({required this.id, required this.title, required this.places, required this.metres});

  static PackWalk? fromJson(Map<String, Object?> j) {
    final places = [
      for (final p in (j['places'] as List?) ?? const [])
        if (p is num) p.toInt(),
    ];
    final id = j['id'];
    return id is! num || places.length < 2
        ? null
        : PackWalk(
            id: id.toInt(),
            title: '${j['title'] ?? 'A walk'}',
            places: places,
            metres: (j['metres'] as num?)?.toInt() ?? 0,
          );
  }

  final int id;
  final String title;

  /// The sights in walking order ([PackPlace.id]).
  final List<int> places;
  final int metres;

  /// On foot, without the stops.
  int get minutes => (metres / 75).ceil();
}

@immutable
class PackService {
  const PackService({
    required this.id,
    required this.name,
    required this.category,
    required this.lat,
    required this.lng,
    this.phone,
    this.hours,
    this.emergency,
    this.checked,
    this.urgent = false,
  });

  factory PackService.fromJson(Map<String, Object?> j) => PackService(
    id: (j['id'] as num).toInt(),
    name: '${j['name'] ?? ''}',
    category: '${j['category'] ?? ''}',
    lat: (j['lat'] as num).toDouble(),
    lng: (j['lng'] as num).toDouble(),
    phone: (j['phone'] as String?)?.trim(),
    hours: (j['hours'] as String?)?.trim(),
    emergency: j['emergency'] as String?,
    checked: j['checked'] as bool?,
    urgent: j['urgent'] == true,
  );

  final int id;
  final String name;
  final String category;
  final double lat;
  final double lng;
  final String? phone;
  final String? hours;

  /// OpenStreetMap's `emergency` tag on hospitals ("yes": has an emergency department).
  final String? emergency;

  /// Whether a hospital of this name is known on this spot elsewhere too; null when nobody looked.
  final bool? checked;

  /// Named when one looks for emergencies in this town.
  final bool urgent;

  /// The order in which help is offered: the nearest first, but a hospital with an emergency ward is worth a kilometre more, and
  /// one that only our map knows two less.
  double order(double? km) {
    var r = km ?? 0;
    if (category == 'hospital') {
      if (emergency == 'yes') r -= 1;
      if (urgent) r -= 0.5;
      if (checked == false || name == 'Hospital') r += 2;
    }
    return open24h ? r - 0.3 : r;
  }

  bool get open24h => hours == '24/7';

  /// The first number when several are listed ("+91 423 244 3999; +91 ...").
  String? get dial {
    final p = phone;
    if (p == null || p.isEmpty) return null;
    final first = p.split(RegExp(r'[;,/]')).first;
    final digits = first.replaceAll(RegExp(r'[^0-9+]'), '');
    return digits.length >= 3 ? digits : null;
  }
}

@immutable
class PackFact {
  const PackFact({
    required this.id,
    required this.text,
    this.placeId,
    this.topic,
    this.seen,
    this.confidence = 0.5,
    this.sources = 1,
    this.disputed = false,
    this.cites = const [],
  });

  factory PackFact.fromJson(Map<String, Object?> j) => PackFact(
    id: (j['id'] as num).toInt(),
    text: '${j['text'] ?? ''}',
    placeId: (j['place_id'] as num?)?.toInt(),
    topic: j['topic'] as String?,
    seen: DateTime.tryParse('${j['seen'] ?? ''}'),
    confidence: (j['confidence'] as num?)?.toDouble() ?? 0.5,
    sources: (j['sources'] as num?)?.toInt() ?? 1,
    disputed: j['status'] == 'conflicting',
    cites: [
      for (final c in (j['cite'] as List?) ?? const [])
        if (c is Map) PackCite.fromJson(c.cast<String, Object?>()),
    ],
  );

  final int id;
  final String text;
  final int? placeId;
  final String? topic;
  final DateTime? seen;
  final double confidence;

  /// How many independent sources say it.
  final int sources;

  /// Sources disagree.
  final bool disputed;
  final List<PackCite> cites;
}

@immutable
class PackCite {
  const PackCite({this.url, this.label, this.kind, this.at});

  factory PackCite.fromJson(Map<String, Object?> j) => PackCite(
    url: j['url'] as String?,
    label: j['label'] as String?,
    kind: j['kind'] as String?,
    at: _seconds(j['at']),
  );

  /// 222, or "3:42" as older guides write it.
  static int? _seconds(Object? v) {
    if (v is num) return v.toInt();
    final m = RegExp(r'^\s*(?:(\d+):)?(\d{1,2}):(\d{2})\s*$').firstMatch('${v ?? ''}');
    return m == null ? null : int.parse(m[1] ?? '0') * 3600 + int.parse(m[2]!) * 60 + int.parse(m[3]!);
  }

  final String? url;
  final String? label;

  /// osm, wikivoyage, wikipedia, youtube, youtube_comment, web.
  final String? kind;

  /// Seconds into a video where the tip is said.
  final int? at;

  String get title {
    final l = label?.trim();
    if (l != null && l.isNotEmpty) return l;
    return switch (kind) {
      'wikivoyage' => 'Wikivoyage',
      'wikipedia' => 'Wikipedia',
      'osm' => 'OpenStreetMap',
      'youtube' => 'YouTube video',
      'youtube_comment' => 'Viewer comment',
      _ => Uri.tryParse(url ?? '')?.host.replaceFirst('www.', '') ?? 'Source',
    };
  }
}

String placeCategoryLabel(String c) => switch (c) {
  'viewpoint' => 'Viewpoint',
  'museum' => 'Museum',
  'zoo' => 'Zoo',
  'park' => 'Park or garden',
  'nature' => 'Nature',
  'heritage' => 'Heritage',
  'religious' => 'Place of worship',
  'market' => 'Market',
  'shopping' => 'Shopping',
  'food' => 'Food',
  'nightlife' => 'Cafe or bar',
  'activity' => 'Activity',
  'transport' => 'Transport',
  'accommodation' => 'Stay',
  'hospital' => 'Hospital',
  'clinic' => 'Clinic',
  'police' => 'Police',
  'pharmacy' => 'Pharmacy',
  'atm' => 'ATM',
  'toilets' => 'Toilets',
  'fuel' => 'Fuel',
  'information' => 'Tourist information',
  _ => 'Sight',
};

double distanceKm(double lat1, double lng1, double lat2, double lng2) {
  const r = 6371.0;
  final dLat = (lat2 - lat1) * math.pi / 180;
  final dLng = (lng2 - lng1) * math.pi / 180;
  final a =
      math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(lat1 * math.pi / 180) * math.cos(lat2 * math.pi / 180) * math.sin(dLng / 2) * math.sin(dLng / 2);
  return 2 * r * math.asin(math.min(1, math.sqrt(a)));
}

String formatKm(double km) =>
    km < 0.975 ? '${(km * 1000 / 50).round() * 50} m' : '${km.toStringAsFixed(km < 9.95 ? 1 : 0)} km';

/// The offline city packs downloaded to this phone (see [CityGuides.downloadPack]).
class CityPacks {
  CityPacks._(this._guides);

  static final instance = CityPacks._(CityGuidesService.instance);

  final CityGuides _guides;
  final _cache = <int, (int, CityPack)>{};

  /// Changes when a pack is read for the first time or replaced.
  final revision = ValueNotifier<int>(0);

  /// The packs on the phone, by name.
  Future<List<CityPack>> onPhone() async {
    final versions = await _guides.packVersions();
    final out = <CityPack>[];
    for (final MapEntry(key: id, value: v) in versions.entries) {
      final p = await load(id, version: v);
      if (p != null) out.add(p);
    }
    out.sort((a, b) => a.name.compareTo(b.name));
    return out;
  }

  /// The pack for city [id], or null when it is not on the phone or cannot be read.
  Future<CityPack?> load(int id, {int? version}) async {
    version ??= (await _guides.packVersions())[id];
    if (version == null) return null;
    final cached = _cache[id];
    if (cached != null && cached.$1 == version) return cached.$2;
    try {
      final file = await _guides.packFile(id);
      if (!await file.exists()) return null;
      final pack = await compute(_parse, await file.readAsBytes());
      _cache[id] = (version, pack);
      revision.value++;
      return pack;
    } catch (e) {
      debugPrint('[guides] pack $id unreadable: $e');
      return null;
    }
  }

  /// The pack covering ([lat], [lng]), else the nearest within [withinKm].
  Future<CityPack?> near(double lat, double lng, {double withinKm = 40}) async {
    final packs = await onPhone();
    for (final p in packs) {
      if (p.covers(lat, lng)) return p;
    }
    CityPack? best;
    var bestKm = withinKm;
    for (final p in packs) {
      final (a, o) = (p.lat, p.lng);
      if (a == null || o == null) continue;
      final d = distanceKm(lat, lng, a, o);
      if (d < bestKm) {
        best = p;
        bestKm = d;
      }
    }
    return best;
  }

  /// The pack for a city named [name] (or one of its other names).
  Future<CityPack?> named(String name) async {
    final want = _norm(name);
    if (want.isEmpty) return null;
    for (final p in await onPhone()) {
      if ([p.name, ...p.aliases].any((n) => _norm(n) == want)) return p;
    }
    return null;
  }

  static String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
}

CityPack _parse(Uint8List bytes) {
  var b = bytes;
  if (b.length > 2 && b[0] == 0x1f && b[1] == 0x8b) b = Uint8List.fromList(gzip.decode(b));
  return CityPack.fromJson(jsonDecode(utf8.decode(b)) as Map<String, Object?>);
}
