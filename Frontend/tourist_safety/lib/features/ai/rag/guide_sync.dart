import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:saarthi_core/saarthi_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/net/connectivity_service.dart';
import '../../../core/net/wifi_only.dart';
import '../../../core/places/free_picture.dart';
import '../assistant/city_context.dart';
import '../assistant/user_context.dart';
import 'city_guides.dart';
import 'guide_vectors.dart' show everywhere;

/// Why a guide is worth having on the phone.
enum GuideReason {
  /// The traveller is in this city now.
  here,

  /// The trip has a stop here soon.
  trip,

  /// The phone has an older version.
  update,
}

class GuideSuggestion {
  const GuideSuggestion(this.info, this.reason);

  final GuideInfo info;
  final GuideReason reason;

  /// For the guides screen: "You are here", "On your trip", "Newer version".
  String get label => switch (reason) {
    GuideReason.here => 'You are here',
    GuideReason.trip => 'On your trip',
    GuideReason.update => 'Newer version',
  };
}

String _norm(String s) => s.toLowerCase().replaceAll(RegExp('[^a-z]'), '');

/// Whether [place] (a geocoded city, an itinerary stop, a district) is [guideCity]. Exact after
/// normalising, or one contains the other ("New Delhi" and "Delhi", "Jaipur Rural" and "Jaipur").
bool sameCity(String guideCity, String place) {
  final a = _norm(guideCity), b = _norm(place);
  if (a.isEmpty || b.length < 3) return false;
  return a == b || b.contains(a) || (a.length >= 4 && a.contains(b));
}

/// The guides worth fetching: the city the traveller is in, then trip stops (in the order given),
/// then newer versions of guides already on the phone. A guide already current is left out.
List<GuideSuggestion> planGuides({
  required List<GuideInfo> available,
  required Map<String, GuideState> have,
  String? here,
  List<String> tripPlaces = const [],
}) {
  bool current(GuideInfo g) {
    final s = have[g.city];
    return s != null &&
        s.status != GuideStatus.failed &&
        s.version >= g.version;
  }

  final out = <GuideSuggestion>[];
  final added = <String>{};
  void add(GuideInfo g, GuideReason r) {
    if (!current(g) && added.add(g.city)) out.add(GuideSuggestion(g, r));
  }

  bool matches(GuideInfo g, String place) =>
      sameCity(g.city, place) || g.aliases.any((a) => sameCity(a, place));

  if (here != null) {
    for (final g in available) {
      if (matches(g, here)) add(g, GuideReason.here);
    }
  }
  for (final place in tripPlaces) {
    for (final g in available) {
      if (matches(g, place)) add(g, GuideReason.trip);
    }
  }
  for (final g in available) {
    if (have.containsKey(g.city)) add(g, GuideReason.update);
  }
  return out;
}

/// One city in the server's prefetch plan (POST /v2/kb/prefetch).
@immutable
class PlannedGuide {
  const PlannedGuide({
    required this.cityId,
    required this.city,
    required this.reason,
    required this.download,
    this.packVersion = 0,
    this.packCurrent = false,
    this.legacyName,
    this.legacyVersion = 0,
  });

  /// The city in the server's registry (its offline pack is /v2/cities/{id}/kb/pack).
  final int cityId;
  final String city;

  /// here: the traveller is in it. next: the next stop of the trip. trip: a later stop.
  final String reason;

  /// now: at once. wifi: soon (on Wi-Fi only, for an app that waits for it). later: not yet.
  final String download;
  final int packVersion;
  final bool packCurrent;

  /// The same guide under /knowledge-base (the assistant's offline search), by name and version.
  final String? legacyName;
  final int legacyVersion;

  static List<PlannedGuide> listFrom(Map<String, Object?> json) => [
    for (final c
        in ((json['cities'] as List?) ?? const []).cast<Map<String, Object?>>())
      () {
        final city = (c['city'] as Map?)?.cast<String, Object?>() ?? const {};
        final kb = (c['kb'] as Map?)?.cast<String, Object?>() ?? const {};
        final legacy = (c['legacy_guide'] as Map?)?.cast<String, Object?>();
        return PlannedGuide(
          cityId: (city['id'] as num?)?.toInt() ?? 0,
          city: '${city['name'] ?? ''}',
          reason: '${c['reason'] ?? 'trip'}',
          download: '${c['download'] ?? 'later'}',
          packVersion: (kb['version'] as num?)?.toInt() ?? 0,
          packCurrent: c['current'] == true,
          legacyName: legacy?['name'] as String?,
          legacyVersion: (legacy?['version'] as num?)?.toInt() ?? 0,
        );
      }(),
  ];
}

/// A guide the traveller needs that is not on the phone, and why, in words for the guides screen.
@immutable
class PackProblem {
  const PackProblem(this.city, this.reason);

  /// The town; empty when not even the list of guides came.
  final String city;
  final String reason;

  static const notMade = 'Not made yet';
  static const offline = 'No internet';
  static const unreadable = 'Could not be read';
  static const wifi = 'Waiting for Wi-Fi';
  static const later = 'Comes 10 days before you go';
  static const noAnswer = 'Saarthi did not answer';
  static const signIn = 'Sign in again';

  /// Trying again now can help.
  bool get canRetry => reason != notMade;

  static String of(Object error) => switch (error) {
    FormatException() => unreadable,
    SocketException() || TimeoutException() => offline,
    http.ClientException(:final message) when message.endsWith(': 401') => signIn,
    http.ClientException() => noAnswer,
    _ => unreadable,
  };
}

/// Keeps the guides the traveller needs on the phone. The server says which (the city they are in,
/// the next stop of the trip, later stops) and when. They come on any network, unless downloads are
/// to wait for Wi-Fi ([WifiOnly]). Runs at start-up, when the server becomes reachable, when the
/// phone has moved 10 km, and when the server says to check again. While the app is closed, the
/// guardian service fetches the same guides into [shared]'s inbox, taken in here at the next run.
/// With a server that has no plan to give, guides are matched by city name as before.
class GuideSync {
  GuideSync(
    this.guides, {
    this.every = const Duration(hours: 6),
    this.maxPerRun = 3,
    this.shared,
  });

  final CityGuides guides;

  /// How often guides already on the phone are checked for newer versions.
  final Duration every;
  final int maxPerRun;

  /// Folder shared with the guardian service: `state.json` (what the phone has, the trip) written
  /// here, `inbox/` filled by the guardian.
  final Future<Directory> Function()? shared;

  /// The guides wanted but not on the phone, after the last run.
  final problems = ValueNotifier<List<PackProblem>>(const []);

  /// The towns the server last named, so a run without internet can still say what is missing.
  List<PlannedGuide> _planned = const [];

  /// The towns this traveller needs guides for, the most urgent first, as of the last run.
  List<PlannedGuide> get planned => _planned;

  static const _lastRunKey = 'ai_guide_sync_at';
  static const _picturesKey = 'ai_guide_pictures';
  static const _minGap = Duration(minutes: 5);
  static const _movedMetres = 10000.0;
  StreamSubscription<NetState>? _sub;
  bool _running = false;
  bool _picturing = false;
  Timer? _first;
  Timer? _next;
  Timer? _watch;
  DateTime? _lastRun;
  double? _lastLat;
  double? _lastLng;
  String? _lastCity;

  void start() {
    _first?.cancel();
    // Not in the first seconds: the app has more urgent work then.
    _first = Timer(const Duration(seconds: 25), () => unawaited(run()));
    _sub ??= ConnectivityService.instance.states
        .where((s) => !s.offline)
        .listen((_) => unawaited(run()));
    // Arriving somewhere new, or coming within reach of the next stop, should not wait for the next
    // scheduled check.
    _watch ??= Timer.periodic(
      const Duration(minutes: 5),
      (_) => unawaited(_checkMoved()),
    );
  }

  void stop() {
    _first?.cancel();
    _next?.cancel();
    _watch?.cancel();
    _watch = null;
    unawaited(_sub?.cancel());
    _sub = null;
  }

  Future<void> _checkMoved() async {
    final lat = _lastLat, lng = _lastLng;
    if (lat == null || lng == null) return;
    try {
      final at = await SaarthiCore.getLastEstimate();
      if (at != null &&
          Geolocator.distanceBetween(lat, lng, at.lat, at.lon) > _movedMetres)
        unawaited(run());
    } catch (_) {}
  }

  void _schedule(Duration after) {
    _next?.cancel();
    _next = Timer(after, () => unawaited(run()));
  }

  /// The Wi-Fi rule was changed: what may come now does, and the guardian hears of it.
  Future<void> ruleChanged() async {
    _lastRun = null;
    await run();
  }

  /// One pass. [force] ignores the timing and the Wi-Fi rule (a traveller asked for it).
  /// Returns the cities whose guides were fetched or taken in.
  Future<List<String>> run({bool force = false}) async {
    if (_running) return const [];
    final net = ConnectivityService.instance.current;
    final now = DateTime.now();
    if (!force && _lastRun != null && now.difference(_lastRun!) < _minGap)
      return const [];
    _running = true;
    _lastRun = now;
    final fetched = <String>[];
    try {
      await guides.restore();
      final dir = await shared?.call();
      if (dir != null) {
        fetched.addAll(await guides.importFrom(Directory('${dir.path}/inbox')));
        await guides.importPacks(Directory('${dir.path}/inbox/packs'));
      }
      if (net.offline) {
        final have = await guides.packVersions();
        final missing = _planned.where((p) => !have.containsKey(p.cityId));
        problems.value = [
          for (final p in missing) PackProblem(p.city, PackProblem.offline),
          if (_planned.isEmpty && have.isEmpty) const PackProblem('', PackProblem.offline),
        ];
        return fetched;
      }
      await WifiOnly.read();
      final may = force || !WifiOnly.holds;

      final where = await CityContext.instance.current();
      double? lat = where.at?.lat, lng = where.at?.lon;
      if (lat == null || lng == null) {
        try {
          final last = await Geolocator.getLastKnownPosition();
          lat = last?.latitude;
          lng = last?.longitude;
        } catch (_) {}
      }
      if (lat != null && lng != null) {
        _lastLat = lat;
        _lastLng = lng;
      }
      final stops = await UserContextService.instance.tripStops();
      await _writeShared(dir, stops);

      final packs = await guides.packVersions();
      final plan = await guides.prefetchPlan(
        lat: lat,
        lng: lng,
        trip: stops,
        have: packs,
      );
      final missing = <PackProblem>[
        if (plan == null) ...[
          for (final p in _planned)
            if (!packs.containsKey(p.cityId)) PackProblem(p.city, PackProblem.noAnswer),
          if (_planned.isEmpty && packs.isEmpty) const PackProblem('', PackProblem.noAnswer),
        ],
      ];
      if (plan != null) {
        _planned = PlannedGuide.listFrom(plan);
        // Taken back on the server: the phone puts them away too.
        for (final id in (plan['gone'] as List? ?? const []).whereType<num>()) {
          await guides.removePack(id.toInt());
        }
        for (final name in (plan['gone_names'] as List? ?? const []).whereType<String>()) {
          if (guides.states.value.containsKey(name)) await guides.remove(name);
        }
        for (final p in _planned) {
          final have = packs.containsKey(p.cityId);
          if (p.packVersion == 0 && !have) missing.add(PackProblem(p.city, PackProblem.notMade));
          final allowed = force || (may && p.download != 'later');
          if (!allowed) {
            if (p.packVersion > 0 && !have)
              missing.add(PackProblem(p.city, p.download == 'later' ? PackProblem.later : PackProblem.wifi));
            continue;
          }
          final name = p.legacyName;
          if (name != null) {
            final have = guides.states.value[name];
            if (have == null ||
                !have.usable ||
                have.version < p.legacyVersion) {
              try {
                await guides.download(
                  GuideInfo(city: name, version: p.legacyVersion, sizeBytes: 0),
                );
                fetched.add(name);
              } catch (e) {
                debugPrint('[guides] sync: $name failed: $e');
              }
            }
          }
          if (p.packVersion > 0 && !p.packCurrent) {
            try {
              final got = await guides.downloadPack(p.cityId, have: packs[p.cityId] ?? 0);
              if (got == null && !have) missing.add(PackProblem(p.city, PackProblem.notMade));
            } catch (e) {
              debugPrint('[guides] sync: pack ${p.city} failed: $e');
              if (!have) missing.add(PackProblem(p.city, PackProblem.of(e)));
            }
          }
        }
        if (may) await _fetchVectors(plan);
        final again = (plan['check_again_s'] as num?)?.toInt() ?? 6 * 3600;
        _schedule(Duration(seconds: again.clamp(600, 6 * 3600)));
      }
      problems.value = missing;
      await _writeShared(dir, stops);
      if (may) unawaited(_fetchPictures());

      // By name: the current city's guide when the city changed (also for guides the server's plan does
      // not cover), newer versions of guides on the phone (every [every]), and the trip's places when the
      // server gave no plan.
      final prefs = await SharedPreferences.getInstance();
      final last = prefs.getInt(_lastRunKey);
      final due =
          force ||
          last == null ||
          now.millisecondsSinceEpoch - last >= every.inMilliseconds;
      final cityChanged = where.city != null && where.city != _lastCity;
      _lastCity = where.city;
      if (due || cityChanged) {
        final me = plan == null
            ? await UserContextService.instance.load()
            : null;
        final suggestions = planGuides(
          available: await guides.available(),
          have: guides.states.value,
          here: where.city,
          tripPlaces: me?.tripPlaces ?? const [],
        );
        var taken = 0;
        for (final s in suggestions) {
          if (taken >= maxPerRun) break;
          final ok = may && (due || s.reason == GuideReason.here);
          if (!ok || fetched.contains(s.info.city)) continue;
          try {
            await guides.download(s.info);
            fetched.add(s.info.city);
            taken++;
          } catch (e) {
            debugPrint('[guides] sync: ${s.info.city} failed: $e');
          }
        }
        if (due && may)
          await prefs.setInt(_lastRunKey, now.millisecondsSinceEpoch);
      }
      if (fetched.isNotEmpty) {
        await _writeShared(dir, stops);
        debugPrint('[guides] sync fetched ${fetched.join(', ')}');
      }
    } catch (e) {
      debugPrint('[guides] sync failed: $e');
    } finally {
      _running = false;
    }
    return fetched;
  }

  /// The vector file of each guide on the phone, so its words are found by meaning (some 20 to 300 KB). One of an older version stays until
  /// the server has the new one: it is made some minutes after the guide.
  Future<void> _fetchVectors(Map<String, Object?> plan) async {
    final have = await guides.vectorStamps();
    if (plan['basics'] case final String stamp when have[everywhere] != stamp) {
      try {
        await guides.downloadVectors(everywhere);
      } catch (e) {
        debugPrint('[guides] sync: the basics failed: $e');
      }
    }
    final there = {
      for (final c in (plan['cities'] as List? ?? const []).whereType<Map>())
        if ((c['city'], c['kb']) case ({'id': final num id}, {'vectors': final String stamp})) id.toInt(): stamp,
    };
    for (final MapEntry(key: id, value: version) in (await guides.packVersions()).entries) {
      if (have[id] case final h? when there[id] == h || !there.containsKey(id) && h.startsWith('v${version}c')) continue;
      try {
        await guides.downloadVectors(id);
      } catch (e) {
        debugPrint('[guides] sync: vectors of $id failed: $e');
      }
    }
  }

  /// The small pictures of the best known sights in the guides they need: then they show at once, and without internet. A guide
  /// whose pictures are all here is left alone until it changes.
  Future<void> _fetchPictures() async {
    if (_picturing) return;
    _picturing = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final versions = await guides.packVersions();
      for (final PlannedGuide(cityId: id) in _planned) {
        final version = versions[id], done = prefs.getStringList(_picturesKey) ?? const [];
        if (version == null || done.contains('$id:$version')) continue;
        final found = await compute(picturesOf, (await guides.packFile(id)).path);
        if (!await FreePicture.fetchAhead([for (final p in found) ?FreePicture.from(p)])) return;
        await prefs.setStringList(_picturesKey, [...done.where((d) => !d.startsWith('$id:')), '$id:$version']);
      }
    } catch (e) {
      debugPrint('[guides] pictures: $e');
    } finally {
      _picturing = false;
    }
  }

  /// The first pictures in a guide's file, whose places stand in the order of their fame.
  @visibleForTesting
  static List<Object?> picturesOf(String path) {
    var bytes = File(path).readAsBytesSync();
    if (bytes.length > 2 && bytes[0] == 0x1f && bytes[1] == 0x8b) bytes = Uint8List.fromList(gzip.decode(bytes));
    final places = (jsonDecode(utf8.decode(bytes)) as Map)['places'] as List? ?? const [];
    return [for (final p in places.whereType<Map>()) ?p['picture']].take(40).toList();
  }

  /// Tells the guardian what the phone has and where the trip goes, so it fetches only what is
  /// missing while the app is closed.
  Future<void> _writeShared(
    Directory? dir,
    List<Map<String, Object?>> stops,
  ) async {
    if (dir == null) return;
    try {
      await dir.create(recursive: true);
      final file = File('${dir.path}/state.json');
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(
        jsonEncode({
          'have': {
            for (final s in guides.states.value.values)
              if (s.usable) s.city: s.version,
          },
          'packs': {
            for (final e in (await guides.packVersions()).entries) '${e.key}': e.value,
          },
          'trip': stops,
          'wifi_only': await WifiOnly.read(),
          'written_at': DateTime.now().toIso8601String(),
        }),
      );
      await tmp.rename(file.path);
    } catch (e) {
      debugPrint('[guides] shared state not written: $e');
    }
  }
}
