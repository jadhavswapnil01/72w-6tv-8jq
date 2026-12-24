import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../services/api_service.dart';

/// Ids the server gives v2 zones when it also sends them to older app versions as circles.
const legacyZoneIdOffset = 10000000;

/// The icon's name for a kind of event, from how the server begins its title ("Scams: fake tickets").
String? iconOfTitle(String title) => const {
  'Violent crime': 'gpp_maybe',
  'Theft and snatching': 'back_hand',
  'Harassment': 'front_hand',
  'Scams': 'currency_rupee',
  'Protest or march': 'campaign',
  'Unrest or prohibitory orders': 'local_police',
  'Road closure or diversion': 'traffic',
  'Road hazard': 'warning',
  'Accident': 'directions_car',
  'Landslide or rockfall': 'landslide',
  'Flooding or waterlogging': 'flood',
  'Fire or collapse': 'local_fire_department',
  'Weather warning': 'thunderstorm',
  'Poor air quality': 'masks',
  'Wild animal sightings': 'pets',
  'Natural hazard': 'landscape',
  'Heavy crowds': 'groups',
  'Health alert': 'medical_services',
  'Transport disruption': 'directions_bus',
  'Isolated after dark': 'nights_stay',
}[title.split(':').first.trim()];

/// How strong a zone is, weakest first.
enum ZoneLevel {
  caution('Be careful'),
  avoid('Avoid if you can'),
  danger('Stay away');

  const ZoneLevel(this.label);

  final String label;

  static ZoneLevel? parse(Object? v) =>
      ZoneLevel.values.where((l) => l.name == v).firstOrNull;
}

/// One step of a zone's timetable: [level] from [from] until [to].
@immutable
class ZoneStep {
  const ZoneStep(this.from, this.to, this.level);

  final DateTime from;
  final DateTime to;
  final ZoneLevel? level;
}

/// A risk zone with its real shape and its times (zones v2): a protest from 4 pm to 9 pm, a
/// stretch that is risky after dark, a landslide closure until it reopens.
@immutable
class ZoneV2 {
  const ZoneV2(this.json);

  /// From the phone's list of alerts (`geofences`): enough to read about it without internet.
  factory ZoneV2.fromRow(Map<String, Object?> r) {
    double number(String key) => (r[key] as num?)?.toDouble() ?? 0;
    final title = '${r['title'] ?? ''}';
    final lat = number('latitude'), lng = number('longitude');
    final dLat = number('radius') / 111320, dLng = dLat / math.max(0.2, math.cos(lat * math.pi / 180));
    return ZoneV2({
      'id': (int.tryParse('${r['id']}') ?? legacyZoneIdOffset) - legacyZoneIdOffset,
      'kind': switch (r['category']) {
        'past' || 'note' => r['category'],
        _ => 'confirmed',
      },
      'level': switch (r['risk_level']) {
        'CRITICAL' => 'danger',
        'HIGH' => 'avoid',
        _ => 'caution',
      },
      'title': title,
      'summary': r['description'],
      'category_label': title.split(':').first,
      'icon': iconOfTitle(title),
      'reasons': [
        for (final x in '${r['reasoning'] ?? ''}'.split('; '))
          if (x.isNotEmpty) x,
      ],
      'center': {'lat': lat, 'lng': lng},
      'bbox': [lat - dLat, lng - dLng, lat + dLat, lng + dLng],
      'valid_until': r['expires_at'],
    });
  }

  final Map<String, Object?> json;

  int get id => (json['id'] as num).toInt();
  int get seq => (json['seq'] as num?)?.toInt() ?? 0;

  /// "confirmed" or "checking" (reported, still being verified).
  String get kind => '${json['kind'] ?? 'confirmed'}';
  bool get checking => kind == 'checking';

  /// Drawn from years of past news (GDELT), not from a live report: always "caution" at most.
  bool get history => kind == 'diffuse';

  /// Happened once and is over: something to know about, never an area to keep away from.
  bool get past => kind == 'past';

  /// Has no place to keep away from (a scam by phone, an illness going round): told, never drawn.
  bool get note => kind == 'note';

  /// Told as information, never as an area.
  bool get goodToKnow => past || note;
  ZoneLevel get level => ZoneLevel.parse(json['level']) ?? ZoneLevel.caution;
  String get title => '${json['title'] ?? 'Risk zone'}';
  String? get summary => _s(json['summary']);
  String? get advice => _s(json['advice']);
  String get category => '${json['category'] ?? 'other'}';
  String get categoryLabel => '${json['category_label'] ?? category}';
  String get icon => '${json['icon'] ?? 'warning'}';
  double? get confidence => (json['confidence'] as num?)?.toDouble();
  List<String> get reasons => [
    for (final r in (json['reasons'] as List? ?? const [])) '$r',
  ];
  List<Map<String, Object?>> get sources => [
    for (final s in (json['sources'] as List? ?? const []).whereType<Map>())
      s.cast<String, Object?>(),
  ];
  DateTime? get validFrom => _date(json['valid_from']);
  DateTime? get validUntil => _date(json['valid_until']);
  DateTime? get updatedAt => _date(json['updated_at']);

  LatLng get center {
    final c = (json['center'] as Map?) ?? const {};
    return LatLng(
      (c['lat'] as num?)?.toDouble() ?? 0,
      (c['lng'] as num?)?.toDouble() ?? 0,
    );
  }

  /// South, west, north, east.
  List<double> get bbox => [
    for (final v in (json['bbox'] as List? ?? const [0, 0, 0, 0]))
      (v as num).toDouble(),
  ];

  List<ZoneStep> get schedule => [
    for (final s in (json['schedule'] as List? ?? const []).whereType<Map>())
      if (_date(s['from']) case final from?)
        if (_date(s['to']) case final to?)
          ZoneStep(from, to, ZoneLevel.parse(s['level'])),
  ];

  /// The level for each hour of the day in India time (a zone that is risky every evening).
  List<ZoneLevel?>? get hourly {
    final h = (json['pattern'] as Map?)?['hourly'];
    if (h is! List || h.length != 24) return null;
    return [for (final x in h) ZoneLevel.parse(x)];
  }

  /// True when the level changes with the time of day or follows a timetable.
  bool get timed => schedule.isNotEmpty || hourly != null;

  /// The zone's polygons, each an outer ring and its holes.
  List<List<List<LatLng>>> get polygons => [
    for (final p in (json['rings'] as List? ?? const []).whereType<List>())
      [for (final r in p) decodePolyline('$r')],
  ];

  /// The level at [at] (null: not in force then). The same rules as the server: the timetable
  /// first, then the hourly pattern until the zone ends.
  ZoneLevel? levelAt(DateTime at) {
    if (goodToKnow) return null;
    final steps = schedule;
    for (final s in steps) {
      if (!at.isBefore(s.from) && at.isBefore(s.to)) return s.level;
    }
    if (steps.isNotEmpty && at.isBefore(steps.last.to)) return null;
    final until = validUntil;
    final h = hourly;
    if (h != null && until != null && at.isBefore(until)) {
      return h[at.toUtc().add(const Duration(hours: 5, minutes: 30)).hour];
    }
    if (h == null && steps.isEmpty && (until == null || at.isBefore(until))) {
      return level;
    }
    return null;
  }

  /// When the level next changes after [at], and to what (for "until 9 pm" and "from 6 pm").
  (DateTime, ZoneLevel?)? nextChange(DateTime at) {
    final now = levelAt(at);
    // Timetable steps are 30 minutes long and start on the hour or the half hour.
    var t = DateTime(at.year, at.month, at.day, at.hour, at.minute < 30 ? 30 : 0);
    if (at.minute >= 30) t = t.add(const Duration(hours: 1));
    final end = validUntil;
    for (var i = 0; i < 96; i++) {
      if (end != null && !t.isBefore(end)) return now == null ? null : (end, null);
      final l = levelAt(t);
      if (l != now) return (t, l);
      t = t.add(const Duration(minutes: 30));
    }
    return null;
  }

  bool contains(double lat, double lng) {
    for (final p in polygons) {
      if (p.isEmpty || !_inRing(p.first, lat, lng)) continue;
      if (p.skip(1).any((hole) => _inRing(hole, lat, lng))) continue;
      return true;
    }
    return false;
  }

  /// True when a way drawn as [line] leads through this zone.
  bool crossedBy(List<LatLng> line) {
    final shapes = [
      for (final p in polygons)
        if (p.isNotEmpty) p,
    ];
    final rim = [for (final p in shapes) ...p.first];
    if (rim.isEmpty || line.isEmpty) return false;
    final lats = [for (final p in rim) p.latitude], lngs = [for (final p in rim) p.longitude];
    final (south, north) = (lats.reduce(math.min), lats.reduce(math.max));
    final (west, east) = (lngs.reduce(math.min), lngs.reduce(math.max));
    bool inside(double lat, double lng) => shapes.any(
      (p) => _inRing(p.first, lat, lng) && !p.skip(1).any((hole) => _inRing(hole, lat, lng)),
    );
    for (var i = 0; i < line.length; i++) {
      final a = line[i], b = line[math.min(i + 1, line.length - 1)];
      if (math.max(a.latitude, b.latitude) < south ||
          math.min(a.latitude, b.latitude) > north ||
          math.max(a.longitude, b.longitude) < west ||
          math.min(a.longitude, b.longitude) > east) {
        continue;
      }
      // A straight road has few points: look about every 40 m.
      final dLat = b.latitude - a.latitude, dLng = b.longitude - a.longitude;
      final steps = math.max(1, (math.max(dLat.abs(), dLng.abs()) / 0.0004).ceil());
      for (var k = 0; k <= steps; k++) {
        if (inside(a.latitude + dLat * k / steps, a.longitude + dLng * k / steps)) return true;
      }
    }
    return false;
  }

  static bool _inRing(List<LatLng> ring, double lat, double lng) {
    var inside = false;
    for (var i = 0, j = ring.length - 1; i < ring.length; j = i++) {
      final a = ring[i], b = ring[j];
      if ((a.latitude > lat) != (b.latitude > lat) &&
          lng <
              (b.longitude - a.longitude) *
                      (lat - a.latitude) /
                      (b.latitude - a.latitude) +
                  a.longitude) {
        inside = !inside;
      }
    }
    return inside;
  }

  static String? _s(Object? v) =>
      v == null || '$v'.trim().isEmpty ? null : '$v'.trim();

  static DateTime? _date(Object? v) =>
      v == null ? null : DateTime.tryParse('$v')?.toLocal();
}

/// Google's encoded polyline format (the server sends rings this way: about a fifth of JSON).
List<LatLng> decodePolyline(String s) {
  final out = <LatLng>[];
  var i = 0, lat = 0, lng = 0;
  int next() {
    var shift = 0, result = 0, b = 0;
    do {
      b = s.codeUnitAt(i++) - 63;
      result |= (b & 0x1f) << shift;
      shift += 5;
    } while (b >= 0x20 && i < s.length);
    return (result & 1) != 0 ? ~(result >> 1) : result >> 1;
  }

  while (i < s.length) {
    lat += next();
    if (i >= s.length) break;
    lng += next();
    out.add(LatLng(lat / 1e5, lng / 1e5));
  }
  return out;
}

/// Zones v2 kept on the phone: synced per area (1 degree squares, about 110 km) from
/// `GET /v2/zones/sync`, which returns only what changed since the last call, so a phone on a slow
/// network downloads a zone once. Saved to a file, so the map shows them offline.
class ZonesV2Store {
  ZonesV2Store._();
  static final instance = ZonesV2Store._();

  final _zones = <int, ZoneV2>{};
  final _tiles = <String, int>{};
  final _tileSyncedAt = <String, DateTime>{};

  /// Bumped whenever the zones change; the map redraws.
  final revision = ValueNotifier<int>(0);

  /// False when the server has no zones v2 yet (then the map keeps its circles).
  bool available = true;
  DateTime? _retryAt;
  Future<void>? _loading;
  final _syncing = <String>{};

  Iterable<ZoneV2> get zones => _zones.values;

  /// Areas this phone has synced: v1 circles for zones inside them are drawn as v2 shapes instead.
  bool covers(double lat, double lng) => _tiles.containsKey(_tile(lat, lng));

  static String _tile(double lat, double lng) =>
      '${lat.floor()}_${lng.floor()}';

  Future<File> _file() async =>
      File('${(await getApplicationSupportDirectory()).path}/zones_v2.json');

  /// Reads the saved zones (once).
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final f = await _file();
      if (!await f.exists()) return;
      final j = jsonDecode(await f.readAsString()) as Map<String, Object?>;
      (j['tiles'] as Map? ?? const {}).forEach(
        (k, v) => _tiles['$k'] = (v as num).toInt(),
      );
      final cutoff = DateTime.now().subtract(const Duration(days: 1));
      for (final z in (j['zones'] as List? ?? const []).whereType<Map>()) {
        final zone = ZoneV2(z.cast<String, Object?>());
        final until = zone.validUntil;
        if (until != null && until.isBefore(cutoff)) continue;
        _zones[zone.id] = zone;
      }
      revision.value++;
    } catch (e) {
      debugPrint('[zones v2] saved zones unreadable: $e');
    }
  }

  Future<void> _save() async {
    try {
      final f = await _file();
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(
        jsonEncode({
          'tiles': _tiles,
          'zones': [for (final z in _zones.values) z.json],
        }),
      );
      await tmp.rename(f.path);
    } catch (e) {
      debugPrint('[zones v2] not saved: $e');
    }
  }

  /// Brings the areas around these points up to date (at most every [minGap] per area).
  Future<void> syncAround(
    Iterable<(double, double)> points, {
    Duration minGap = const Duration(minutes: 5),
  }) async {
    await load();
    final retry = _retryAt;
    if (!available && retry != null && DateTime.now().isBefore(retry)) return;
    final tiles = <String>{
      for (final (lat, lng) in points)
        if (lat != 0 || lng != 0) _tile(lat, lng),
    };
    var changed = false;
    for (final t in tiles.take(12)) {
      final last = _tileSyncedAt[t];
      if (last != null && DateTime.now().difference(last) < minGap) continue;
      if (!_syncing.add(t)) continue;
      try {
        changed |= await _syncTile(t);
        _tileSyncedAt[t] = DateTime.now();
      } catch (e) {
        debugPrint('[zones v2] $t not synced: $e');
      } finally {
        _syncing.remove(t);
      }
    }
    if (changed) {
      revision.value++;
      await _save();
    }
  }

  Future<bool> _syncTile(String tile) async {
    final parts = tile.split('_').map(int.parse).toList();
    final bbox = '${parts[0]},${parts[1]},${parts[0] + 1},${parts[1] + 1}';
    final api = ApiService();
    final base = api.baseUrl
        .replaceFirst(RegExp(r'/api/?$'), '')
        .replaceFirst(RegExp(r'/$'), '');
    var since = _tiles[tile] ?? 0;
    var changed = false;
    for (var page = 0; page < 10; page++) {
      final res = await http
          .get(
            Uri.parse('$base/v2/zones/sync?bbox=$bbox&since=$since&kinds=past'),
            headers: await api.getHeaders(includeAuth: true),
          )
          .timeout(const Duration(seconds: 25));
      if (res.statusCode == 404 || res.statusCode == 503) {
        available = false;
        _retryAt = DateTime.now().add(const Duration(minutes: 30));
        return changed;
      }
      if (res.statusCode != 200) throw http.ClientException('${res.statusCode}');
      available = true;
      final j = jsonDecode(res.body) as Map<String, Object?>;
      for (final z in (j['zones'] as List? ?? const []).whereType<Map>()) {
        final zone = ZoneV2(z.cast<String, Object?>());
        _zones[zone.id] = zone;
        changed = true;
      }
      for (final id in (j['deleted'] as List? ?? const [])) {
        changed |= _zones.remove((id as num).toInt()) != null;
      }
      since = (j['seq'] as num?)?.toInt() ?? since;
      _tiles[tile] = since;
      if (j['more'] != true) break;
    }
    return changed || !_tiles.containsKey(tile);
  }

  /// Zone [id] with its sources and the event behind it (`GET /v2/zones/{id}`); null when gone.
  Future<Map<String, Object?>?> detail(int id) async {
    final api = ApiService();
    final base = api.baseUrl
        .replaceFirst(RegExp(r'/api/?$'), '')
        .replaceFirst(RegExp(r'/$'), '');
    final res = await http
        .get(
          Uri.parse('$base/v2/zones/$id'),
          headers: await api.getHeaders(includeAuth: true),
        )
        .timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) return null;
    return (jsonDecode(res.body) as Map).cast<String, Object?>();
  }
}
