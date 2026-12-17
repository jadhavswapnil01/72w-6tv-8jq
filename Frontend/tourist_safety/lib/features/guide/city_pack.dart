import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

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
  });

  factory CityPack.fromJson(Map<String, Object?> j) {
    final city = (j['city'] as Map?)?.cast<String, Object?>() ?? const {};
    final box = city['bbox'];
    return CityPack(
      id: (city['id'] as num?)?.toInt() ?? 0,
      name: '${city['name'] ?? 'City'}',
      state: city['state'] as String?,
      lat: (city['lat'] as num?)?.toDouble(),
      lng: (city['lng'] as num?)?.toDouble(),
      bbox: box is List && box.length == 4 ? [for (final v in box) (v as num).toDouble()] : null,
      aliases: [for (final a in (city['aliases'] as List?) ?? const []) '$a'],
      version: (j['version'] as num?)?.toInt() ?? 1,
      generatedAt: DateTime.tryParse('${j['generated_at'] ?? ''}'),
      sections: [
        for (final s in _maps(j['sections']))
          if ('${s['body'] ?? ''}'.trim().isNotEmpty) GuideSectionData.fromJson(s),
      ],
      places: [for (final p in _maps(j['places'])) PackPlace.fromJson(p)],
      services: [
        for (final p in _maps(j['services']))
          if (p['lat'] is num && p['lng'] is num) PackService.fromJson(p),
      ],
      facts: {for (final f in _maps(j['facts'])) (f['id'] as num).toInt(): PackFact.fromJson(f)},
      attribution: [for (final a in (j['attribution'] as List?) ?? const []) '$a'],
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
  final List<PackService> services;
  final Map<int, PackFact> facts;
  final List<String> attribution;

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
      facts.values.where((f) => f.placeId == placeId).toList()
        ..sort((a, b) => b.confidence.compareTo(a.confidence));

  static Iterable<Map<String, Object?>> _maps(Object? v) =>
      (v is List ? v : const []).whereType<Map>().map((m) => m.cast<String, Object?>());
}

@immutable
class GuideSectionData {
  const GuideSectionData({
    required this.slug,
    required this.title,
    required this.icon,
    required this.paragraphs,
    this.factIds = const [],
  });

  factory GuideSectionData.fromJson(Map<String, Object?> j) => GuideSectionData(
    slug: '${j['slug'] ?? ''}',
    title: '${j['title'] ?? ''}',
    icon: '${j['icon'] ?? 'info'}',
    paragraphs: [
      for (final p in '${j['body'] ?? ''}'.split(RegExp(r'\n\s*\n')))
        if (p.trim().isNotEmpty) p.trim(),
    ],
    factIds: [for (final i in (j['fact_ids'] as List?) ?? const []) (i as num).toInt()],
  );

  final String slug;
  final String title;

  /// A Material icon name.
  final String icon;
  final List<String> paragraphs;
  final List<int> factIds;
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

  String? get about {
    final s = card['summary'] ?? summary;
    return s is String && s.trim().isNotEmpty ? s.trim() : null;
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
    at: (j['at'] as num?)?.toInt(),
  );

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
      math.cos(lat1 * math.pi / 180) *
          math.cos(lat2 * math.pi / 180) *
          math.sin(dLng / 2) *
          math.sin(dLng / 2);
  return 2 * r * math.asin(math.min(1, math.sqrt(a)));
}

String formatKm(double km) =>
    km < 1 ? '${(km * 1000 / 50).round() * 50} m' : '${km.toStringAsFixed(km < 10 ? 1 : 0)} km';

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
