import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'guide_vectors.dart' show GuideVectors;
import 'kb_chunker.dart';
import 'keyword_search.dart';

/// A city guide the server offers (`/knowledge-base/list`).
@immutable
class GuideInfo {
  const GuideInfo({
    required this.city,
    required this.version,
    required this.sizeBytes,
    this.description,
    this.aliases = const [],
  });

  final String city;
  final int version;
  final int sizeBytes;
  final String? description;

  /// Other names of the city ("Bangalore" for "Bengaluru"), so the geocoder's name finds the guide.
  final List<String> aliases;

  static List<GuideInfo> listFrom(Map<String, Object?> json) => [
    for (final g
        in ((json['knowledge_bases'] as List?) ?? const [])
            .cast<Map<String, Object?>>())
      GuideInfo(
        city: g['city_name']! as String,
        version: (g['version'] as num?)?.toInt() ?? 1,
        sizeBytes: (g['file_size_bytes'] as num?)?.toInt() ?? 0,
        description: g['description'] as String?,
        aliases: [for (final a in (g['aliases'] as List?) ?? const []) '$a'],
      ),
  ];
}

/// The vector index of one guide (flutter_edge_ai_rag in the app, a fake in tests).
abstract interface class GuideIndex {
  /// Embeds [chunks] from [startAt] on (0 starts the index afresh). Stops early, keeping what is
  /// done, when [shouldStop] returns true. [onProgress] fires after each passage with the number
  /// done so far; [onCheckpoint] after those passages were written to disk, so a resume can start
  /// there.
  Future<void> build(
    List<KbChunk> chunks, {
    int startAt = 0,
    bool Function()? shouldStop,
    void Function(int done, int total)? onProgress,
    Future<void> Function(int done)? onCheckpoint,
  });

  /// Passage ids, best first.
  Future<List<String>> search(String query, int topK);

  Future<void> dispose();
}

/// Opens the index at [location], or returns null when no embedder is installed.
typedef GuideIndexOpener = Future<GuideIndex?> Function(String location);

/// Why indexing should wait, or null when it can go ahead. Asked before an automatic run; a
/// traveller who taps "Index now" overrides it.
enum IndexBlock {
  batterySaver(
    'Battery saver is on, so the guide will be indexed when you plug in or tap Index now.',
  ),
  lowBattery(
    'The battery is low, so the guide will be indexed when you plug in or tap Index now.',
  ),
  lowStorage(
    'There is not enough free storage to index this guide. Free some space, then tap Index now.',
  );

  const IndexBlock(this.message);

  final String message;
}

typedef IndexPolicy = Future<IndexBlock?> Function(int passages);

/// A rough size for a guide's index: an embedding (a few KB) plus the passage text and its search
/// index, per passage. An estimate for the "enough storage?" check, not a measurement.
int estimateIndexBytes(int passages) => passages * 8 * 1024;

/// downloading: fetching the passages. keywordOnly: usable by keyword; indexing has not run, was
/// held back ([GuideState.note]), was paused by the traveller ([GuideState.paused]) or was
/// interrupted ([GuideState.done] says how far it got). indexing: embedding passages. ready: fully
/// indexed. (The values are the app's original five, so screens that switch on them still compile.)
enum GuideStatus { downloading, keywordOnly, indexing, ready, failed }

@immutable
class GuideState {
  const GuideState(
    this.city,
    this.status, {
    this.version = 0,
    this.passages = 0,
    this.done = 0,
    this.error,
    this.note,
    this.paused = false,
    this.startedAtMs,
    this.startedAtDone = 0,
  });

  final String city;
  final GuideStatus status;
  final int version;
  final int passages;

  /// Passages already embedded (kept across an interruption, so indexing resumes).
  final int done;
  final String? error;

  /// Why indexing is waiting (battery, storage), for the guide's row in the model hub.
  final String? note;

  /// The traveller stopped indexing; it continues when they ask (see [CityGuides.resumeIndexing]).
  final bool paused;
  final int? startedAtMs;
  final int startedAtDone;

  bool get usable =>
      status == GuideStatus.keywordOnly ||
      status == GuideStatus.ready ||
      status == GuideStatus.indexing;

  /// 0..1 while indexing or partly indexed.
  double get progress => passages == 0
      ? (status == GuideStatus.ready ? 1 : 0)
      : (done / passages).clamp(0.0, 1.0);

  /// Time left, once enough passages have gone through to know the speed.
  Duration? get eta {
    final from = startedAtMs;
    final gained = done - startedAtDone;
    if (status != GuideStatus.indexing || from == null || gained < 5)
      return null;
    final perPassageMs =
        (DateTime.now().millisecondsSinceEpoch - from) / gained;
    return Duration(milliseconds: (perPassageMs * (passages - done)).round());
  }
}

class GuideException implements Exception {
  const GuideException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Downloaded city guides: the passages on disk, an index per city when an
/// embedder is installed (hybrid search), keyword search otherwise.
class CityGuides {
  CityGuides({
    required http.Client client,
    required String Function() baseUrl,
    required Future<Map<String, String>> Function() headers,
    required Future<Directory> Function() directory,
    required GuideIndexOpener openIndex,
    IndexPolicy? policy,
  }) : _client = client,
       _baseUrl = baseUrl,
       _headers = headers,
       _directory = directory,
       _openIndex = openIndex,
       _policy = policy;

  final http.Client _client;
  final String Function() _baseUrl;
  final Future<Map<String, String>> Function() _headers;
  final Future<Directory> Function() _directory;
  final GuideIndexOpener _openIndex;
  final IndexPolicy? _policy;

  static const _prefsKey = 'ai_city_guides';

  /// Every guide on the phone (or being fetched), by city.
  final states = ValueNotifier<Map<String, GuideState>>(const {});

  final _chunks = <String, List<KbChunk>>{};
  final _indexes = <String, GuideIndex>{};
  final _indexing = <String>{};
  final _stopRequested = <String>{};
  final _paused = <String>{};

  Future<void>? _restored;

  /// Reads once which guides are on the phone. Everything that uses or changes the list waits for it: a list that was not read yet found no
  /// passages, and saving it forgot every guide that came before.
  Future<void> restore() => _restored ??= _read().onError((Object e, _) {
    _restored = null;
    debugPrint('[guides] the list on the phone was not read: $e');
  });

  Future<void> _read() async {
    final raw = (await SharedPreferences.getInstance()).getString(_prefsKey);
    final saved = raw == null
        ? const <String, Map<String, Object?>>{}
        : (jsonDecode(raw) as Map<String, Object?>).cast<String, Map<String, Object?>>();
    final forgotten = await _forgotten({for (final city in saved.keys) '${citySlug(city)}.json'});
    states.value = {
      for (final s in forgotten) s.city: s,
      for (final MapEntry(key: city, value: s) in saved.entries)
        city: GuideState(
          city,
          s['indexed'] == true ? GuideStatus.ready : GuideStatus.keywordOnly,
          version: (s['version']! as num).toInt(),
          passages: (s['passages']! as num).toInt(),
          // An interrupted run resumes from here.
          done: s['indexed'] == true
              ? (s['passages']! as num).toInt()
              : (s['done'] as num?)?.toInt() ?? 0,
        ),
      ...states.value,
    };
    if (forgotten.isNotEmpty) await _save();
  }

  /// Guides whose passages are here although the list does not name them ([known]: the files it names).
  Future<List<GuideState>> _forgotten(Set<String> known) async {
    final dir = await _directory();
    if (!await dir.exists()) return const [];
    final out = <GuideState>[];
    for (final f in dir.listSync().whereType<File>()) {
      final name = f.uri.pathSegments.last;
      if (!name.endsWith('.json') || known.contains(name)) continue;
      try {
        final j = jsonDecode(await f.readAsString());
        if (j case {'city': final String city, 'version': final num version, 'chunks': final List chunks} when '${citySlug(city)}.json' == name) {
          out.add(GuideState(city, GuideStatus.keywordOnly, version: version.toInt(), passages: chunks.length));
        }
      } catch (e) {
        debugPrint('[guides] $name unreadable: $e');
      }
    }
    return out;
  }

  Future<List<GuideInfo>> available() async {
    final res = await _client
        .get(
          Uri.parse('${_baseUrl()}/knowledge-base/list'),
          headers: await _headers(),
        )
        .timeout(const Duration(seconds: 15));
    if (res.statusCode != 200)
      throw GuideException(
        'Could not load the list of city guides (${res.statusCode}).',
      );
    return GuideInfo.listFrom(jsonDecode(res.body) as Map<String, Object?>);
  }

  /// Fetches [guide], keeps its passages, and indexes them when an embedder is installed.
  Future<void> download(GuideInfo guide) async {
    await restore();
    final city = guide.city;
    _paused.remove(city);
    await cancelIndexing(city);
    await _indexes.remove(city)?.dispose();
    _set(GuideState(city, GuideStatus.downloading, version: guide.version));
    final List<KbChunk> chunks;
    try {
      final res = await _client
          .get(
            Uri.parse(
              '${_baseUrl()}/knowledge-base/get-kb-json/${Uri.encodeComponent(city)}',
            ),
            headers: await _headers(),
          )
          .timeout(const Duration(seconds: 30));
      if (res.statusCode != 200)
        throw http.ClientException('guide ${res.statusCode}');
      final body = jsonDecode(res.body) as Map<String, Object?>;
      chunks = await _keep(
        city,
        guide.version,
        (body['data']! as Map).cast<String, Object?>(),
      );
    } catch (e) {
      debugPrint('[guides] download $city failed: $e');
      const message =
          'The guide did not download. Check the connection, then try again.';
      _set(
        GuideState(
          city,
          GuideStatus.failed,
          version: guide.version,
          error: message,
        ),
      );
      throw const GuideException(message);
    }
    _chunks[city] = chunks;
    _set(
      GuideState(
        city,
        GuideStatus.keywordOnly,
        version: guide.version,
        passages: chunks.length,
      ),
    );
    await _save();
    debugPrint('[guides] $city v${guide.version}: ${chunks.length} passages');
    // No on-phone embedding run: passages are searched by keyword, which needs nothing prepared. A guide already
    // indexed on this phone keeps its index; indexing happens only when asked for ([indexCity] with force).
  }

  /// Splits a guide into passages and writes them to disk.
  Future<List<KbChunk>> _keep(
    String city,
    int version,
    Map<String, Object?> data,
  ) async {
    final chunks = chunkGuide(data, city);
    final file = await _chunksFile(city);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(
      jsonEncode({
        'city': city,
        'version': version,
        'chunks': [for (final c in chunks) c.toJson()],
      }),
    );
    await tmp.rename(file.path);
    return chunks;
  }

  /// Takes in guides the guardian downloaded while the app was closed: each file in [inbox] is a
  /// `/knowledge-base/get-kb-json` answer. A guide newer than the one on the phone replaces it; every
  /// file is removed once read. Returns the cities taken in.
  Future<List<String>> importFrom(Directory inbox) async {
    if (!await inbox.exists()) return const [];
    await restore();
    final taken = <String>[];
    for (final f in inbox.listSync().whereType<File>()) {
      if (!f.path.endsWith('.json')) continue;
      try {
        final body = jsonDecode(await f.readAsString()) as Map<String, Object?>;
        final city = body['city_name'] as String?;
        final version = (body['version'] as num?)?.toInt() ?? 1;
        final data = body['data'];
        final have = city == null ? null : states.value[city];
        final newer = have == null || !have.usable || have.version < version;
        if (city != null && data is Map && newer) {
          _paused.remove(city);
          await cancelIndexing(city);
          await _indexes.remove(city)?.dispose();
          final chunks = await _keep(
            city,
            version,
            data.cast<String, Object?>(),
          );
          _chunks[city] = chunks;
          _set(
            GuideState(
              city,
              GuideStatus.keywordOnly,
              version: version,
              passages: chunks.length,
            ),
          );
          taken.add(city);
          debugPrint('[guides] $city v$version taken in from the guardian');
        }
      } catch (e) {
        debugPrint('[guides] guide file ${f.path} unreadable: $e');
      }
      try {
        await f.delete();
      } catch (_) {}
    }
    if (taken.isNotEmpty) await _save();
    return taken;
  }

  static const _packsKey = 'ai_city_packs';

  /// Changes each time an offline city pack is downloaded (the Home card and guide list listen).
  final packsChanged = ValueNotifier<int>(0);

  /// The offline city packs on the phone: city id (server registry) to version.
  Future<Map<int, int>> packVersions() async {
    final raw = (await SharedPreferences.getInstance()).getString(_packsKey);
    if (raw == null) return {};
    return {
      for (final MapEntry(:key, :value)
          in (jsonDecode(raw) as Map<String, Object?>).entries)
        if (int.tryParse(key) case final id?) id: (value! as num).toInt(),
    };
  }

  /// The towns that have a guide or get one, with how full each is (`/v2/kb/guides`). Throws when it did not come.
  Future<List<Map<String, Object?>>> listing() async {
    final res = await _client
        .get(Uri.parse('${_baseUrl()}/v2/kb/guides'), headers: await _headers())
        .timeout(const Duration(seconds: 15));
    if (res.statusCode == 404) return const []; // a server from before this list
    if (res.statusCode != 200) throw http.ClientException('guides: ${res.statusCode}');
    final body = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, Object?>;
    return ((body['guides'] as List?) ?? const []).cast<Map<String, Object?>>();
  }

  static const _vectorsKey = 'ai_guide_vectors';

  /// The vector files on the phone (guide_vectors.dart): city id to the stamp of the file.
  Future<Map<int, String>> vectorStamps() async {
    final raw = (await SharedPreferences.getInstance()).getString(_vectorsKey);
    if (raw == null) return {};
    return {
      for (final MapEntry(:key, :value) in (jsonDecode(raw) as Map<String, Object?>).entries)
        if (int.tryParse(key) case final id?) id: '$value',
    };
  }

  Future<void> _stampVectors(int cityId, String? stamp) async {
    final stamps = await vectorStamps();
    if (stamp == null && stamps.remove(cityId) == null) return;
    if (stamp != null) stamps[cityId] = stamp;
    await (await SharedPreferences.getInstance()).setString(_vectorsKey, jsonEncode({for (final e in stamps.entries) '${e.key}': e.value}));
  }

  Future<File> vectorFile(int cityId) async => File('${(await packFile(cityId)).path.replaceFirst(RegExp(r'\.json$'), '')}.vec.json');

  /// Downloads the vector file of a guide when the server has another one than the phone. True when there is one now.
  Future<bool> downloadVectors(int cityId) async {
    final have = (await vectorStamps())[cityId];
    final res = await _client
        .get(Uri.parse('${_baseUrl()}/v2/cities/$cityId/kb/vectors?have=${have ?? ''}'), headers: await _headers())
        .timeout(const Duration(seconds: 45));
    if (res.statusCode == 304) return true;
    if (res.statusCode == 404) return have != null; // none yet, or a server from before
    if (res.statusCode != 200) throw http.ClientException('guide vectors $cityId: ${res.statusCode}');
    final read = await compute(GuideVectors.read, res.bodyBytes);
    final file = await vectorFile(cityId), tmp = File('${file.path}.tmp');
    await tmp.writeAsBytes(res.bodyBytes);
    await tmp.rename(file.path);
    await _stampVectors(cityId, res.headers['x-kb-stamp'] ?? '${DateTime.now().millisecondsSinceEpoch}');
    debugPrint('[guides] vectors for city $cityId: ${read.notes.length} statements (${res.bodyBytes.length} bytes)');
    return true;
  }

  /// Takes a city's offline pack off the phone.
  Future<void> removePack(int cityId) async {
    final file = await packFile(cityId), vectors = await vectorFile(cityId);
    if (await file.exists()) await file.delete();
    await _stampVectors(cityId, null);
    if (await vectors.exists()) await vectors.delete();
    final versions = await packVersions()
      ..remove(cityId);
    await (await SharedPreferences.getInstance()).setString(
      _packsKey,
      jsonEncode({for (final e in versions.entries) '${e.key}': e.value}),
    );
    packsChanged.value++;
  }

  /// The file of a city's offline pack (sections, places with coordinates, hospitals, police, ATMs,
  /// toilets, facts with their sources), for the city guide screens.
  Future<File> packFile(int cityId) async {
    final dir = Directory('${(await _directory()).path}/packs');
    await dir.create(recursive: true);
    return File('${dir.path}/city-$cityId.json');
  }

  /// Downloads a city's offline pack unless the phone has version [have]. Returns the version now on
  /// the phone, or null when the server has none yet (it is being prepared). Throws when it could not be fetched
  /// ([http.ClientException], [TimeoutException]) or not be read ([FormatException]).
  Future<int?> downloadPack(int cityId, {int have = 0}) async {
    final res = await _client
        .get(
          Uri.parse('${_baseUrl()}/v2/cities/$cityId/kb/pack?have=$have'),
          headers: await _headers(),
        )
        .timeout(const Duration(seconds: 45));
    if (res.statusCode == 304) return have;
    if (res.statusCode == 404) return null;
    if (res.statusCode != 200) throw http.ClientException('guide $cityId: ${res.statusCode}');
    return _keepPack(cityId, res.bodyBytes, fallback: int.tryParse(res.headers['x-kb-version'] ?? '') ?? 1);
  }

  /// Reads [bytes] (JSON, packed or not) before it replaces the pack on the phone. Returns its version.
  Future<int> _keepPack(int cityId, Uint8List bytes, {int fallback = 1, int newerThan = -1}) async {
    // Normally unpacked by the HTTP client already (Content-Encoding: gzip).
    if (bytes.length > 2 && bytes[0] == 0x1f && bytes[1] == 0x8b)
      bytes = Uint8List.fromList(gzip.decode(bytes));
    final pack = jsonDecode(utf8.decode(bytes));
    if (pack is! Map || pack['city'] is! Map) throw const FormatException('not a city guide');
    final version = (pack['version'] as num?)?.toInt() ?? fallback;
    if (version <= newerThan) return newerThan;
    final file = await packFile(cityId);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsBytes(bytes);
    await tmp.rename(file.path);
    final versions = await packVersions()
      ..[cityId] = version;
    await (await SharedPreferences.getInstance()).setString(
      _packsKey,
      jsonEncode({for (final e in versions.entries) '${e.key}': e.value}),
    );
    debugPrint(
      '[guides] pack for city $cityId v$version (${bytes.length} bytes)',
    );
    packsChanged.value++;
    return version;
  }

  /// Takes in the packs the guardian downloaded while the app was closed (`city-<id>.json`, the name they have here).
  /// Every file is removed once read. Returns the city ids taken in.
  Future<List<int>> importPacks(Directory inbox) async {
    if (!await inbox.exists()) return const [];
    final taken = <int>[];
    for (final f in inbox.listSync().whereType<File>()) {
      final id = int.tryParse(RegExp(r'city-(\d+)\.json$').firstMatch(f.path)?.group(1) ?? '');
      if (id == null) continue;
      try {
        final have = (await packVersions())[id] ?? 0;
        if (await _keepPack(id, await f.readAsBytes(), newerThan: have) > have) taken.add(id);
      } catch (e) {
        debugPrint('[guides] pack file ${f.path} unreadable: $e');
      }
      try {
        await f.delete();
      } catch (_) {}
    }
    return taken;
  }

  /// Which guides this phone should hold, from the server (null when it has no answer, for example
  /// before the server has the city registry).
  Future<Map<String, Object?>?> prefetchPlan({
    double? lat,
    double? lng,
    required List<Map<String, Object?>> trip,
    required Map<int, int> have,
  }) async {
    try {
      final res = await _client
          .post(
            Uri.parse('${_baseUrl()}/v2/kb/prefetch'),
            headers: {...await _headers(), 'Content-Type': 'application/json'},
            body: jsonEncode({
              'lat': ?lat,
              'lng': ?lng,
              'trip': trip,
              'have': {for (final e in have.entries) '${e.key}': e.value},
            }),
          )
          .timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) {
        debugPrint('[guides] prefetch plan: ${res.statusCode}');
        return null;
      }
      return jsonDecode(res.body) as Map<String, Object?>;
    } catch (e) {
      debugPrint('[guides] prefetch plan failed: $e');
      return null;
    }
  }

  /// Builds [city]'s index if an embedder is installed; otherwise the guide stays searchable by
  /// keyword. An interrupted or stopped run resumes where it ended. Without [force], the
  /// [IndexPolicy] (battery, storage) may hold it back; the reason is in [GuideState.note].
  Future<void> indexCity(String city, {bool force = false}) async {
    final state = states.value[city];
    if (state == null ||
        !state.usable ||
        state.status == GuideStatus.ready ||
        _indexing.contains(city))
      return;
    final chunks = await _load(city);
    if (chunks.isEmpty) return;
    if (!force && _policy != null) {
      final block = await _policy(chunks.length - state.done);
      if (block != null) {
        debugPrint('[guides] indexing $city waits: ${block.name}');
        _set(
          GuideState(
            city,
            GuideStatus.keywordOnly,
            version: state.version,
            passages: state.passages,
            done: state.done,
            note: block.message,
          ),
        );
        return;
      }
    }
    final index = await _openIndex(await _indexLocation(city));
    if (index == null) return;

    _indexing.add(city);
    _stopRequested.remove(city);
    var startAt = state.done > 0 && state.done < chunks.length ? state.done : 0;
    var done = startAt;
    final watch = Stopwatch()..start();

    void begin() {
      done = startAt;
      _set(
        GuideState(
          city,
          GuideStatus.indexing,
          version: state.version,
          passages: state.passages,
          done: startAt,
          startedAtMs: DateTime.now().millisecondsSinceEpoch,
          startedAtDone: startAt,
        ),
      );
    }

    Future<void> run() => index.build(
      chunks,
      startAt: startAt,
      shouldStop: () => _stopRequested.contains(city),
      onProgress: (d, total) {
        done = d;
        // The screen needs a few updates a second, not one per passage.
        if (d % 5 != 0 && d != total) return;
        final s = states.value[city];
        if (s != null && s.status == GuideStatus.indexing) {
          _set(
            GuideState(
              city,
              GuideStatus.indexing,
              version: s.version,
              passages: s.passages,
              done: d,
              startedAtMs: s.startedAtMs,
              startedAtDone: s.startedAtDone,
            ),
          );
        }
      },
      onCheckpoint: (d) => _save(done: {city: d}),
    );

    try {
      begin();
      try {
        await run();
      } catch (e) {
        // A resume that cannot continue (the partial index is unreadable): start over once.
        if (startAt == 0) rethrow;
        debugPrint(
          '[guides] resuming $city at $startAt failed ($e); starting over',
        );
        startAt = 0;
        begin();
        await run();
      }
      if (done >= chunks.length) {
        _indexes[city] = index;
        _set(
          GuideState(
            city,
            GuideStatus.ready,
            version: state.version,
            passages: state.passages,
            done: done,
          ),
        );
        debugPrint(
          '[guides] indexed $city (${chunks.length} passages) in ${watch.elapsedMilliseconds} ms',
        );
      } else {
        await index.dispose();
        final byUser = _paused.contains(city);
        _set(
          GuideState(
            city,
            GuideStatus.keywordOnly,
            version: state.version,
            passages: state.passages,
            done: done,
            paused: byUser,
            note: byUser
                ? 'Indexing paused at $done of ${chunks.length}.'
                : null,
          ),
        );
        debugPrint('[guides] indexing $city stopped at $done/${chunks.length}');
      }
      await _save();
    } catch (e) {
      debugPrint('[guides] indexing $city failed, keyword search stays: $e');
      await index.dispose();
      _set(
        GuideState(
          city,
          GuideStatus.keywordOnly,
          version: state.version,
          passages: state.passages,
        ),
      );
    } finally {
      _indexing.remove(city);
    }
  }

  /// The traveller stops indexing [city]: what is done is kept, and it is not resumed on its own.
  Future<void> pauseIndexing(String city) async {
    _paused.add(city);
    await cancelIndexing(city);
  }

  /// Continues a paused or held-back guide now (ignores the battery and storage policy).
  Future<void> resumeIndexing(String city) {
    _paused.remove(city);
    return indexCity(city, force: true);
  }

  /// Stops indexing [city] after the passage being embedded; what is done is kept.
  Future<void> cancelIndexing(String city) async {
    if (!_indexing.contains(city)) return;
    _stopRequested.add(city);
    while (_indexing.contains(city)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  Future<void>? _pending;

  /// Indexes every guide still searched by keyword (after the embedder installs, or at app start).
  /// A guide the traveller paused is left alone. One run at a time; a call during a run joins it.
  Future<void> indexPending() => _pending ??= () async {
    try {
      for (final s in states.value.values.toList()) {
        if (s.status == GuideStatus.keywordOnly && !_paused.contains(s.city))
          await indexCity(s.city);
      }
    } finally {
      _pending = null;
    }
  }();

  /// The passages that best answer [query], [preferCity]'s guide first.
  Future<List<KbChunk>> search(
    String query, {
    int topK = 4,
    String? preferCity,
  }) async {
    await restore();
    final cities =
        states.value.values.where((s) => s.usable).map((s) => s.city).toList()
          ..sort(
            (a, b) => (b == preferCity ? 1 : 0) - (a == preferCity ? 1 : 0),
          );
    final out = <KbChunk>[];
    for (final city in cities) {
      if (out.length >= topK) break;
      final chunks = await _load(city);
      out.addAll(await _searchCity(city, chunks, query, topK - out.length));
    }
    return out;
  }

  Future<void> remove(String city) async {
    await restore();
    _paused.remove(city);
    await cancelIndexing(city);
    await _indexes.remove(city)?.dispose();
    _chunks.remove(city);
    final dir = await _directory();
    final slug = citySlug(city);
    if (await dir.exists()) {
      for (final f in dir.listSync().whereType<File>()) {
        final name = f.uri.pathSegments.last;
        if (name == '$slug.json' || name.startsWith('$slug-v1.db'))
          await f.delete();
      }
    }
    states.value = {...states.value}..remove(city);
    await _save();
  }

  Future<List<KbChunk>> _searchCity(
    String city,
    List<KbChunk> chunks,
    String query,
    int topK,
  ) async {
    if (states.value[city]?.status == GuideStatus.ready) {
      try {
        final index = _indexes[city] ??= (await _openIndex(
          await _indexLocation(city),
        ))!;
        final byId = {for (final c in chunks) c.id: c};
        // A resumed build may hold a passage twice; each shows once.
        final seen = <String>{};
        return [
          for (final id in await index.search(query, topK + 2))
            if (seen.add(id)) ?byId[id],
        ].take(topK).toList();
      } catch (e) {
        debugPrint(
          '[guides] index search for $city failed, using keywords: $e',
        );
      }
    }
    return keywordSearch(chunks, query, topK: topK);
  }

  Future<List<KbChunk>> _load(String city) async {
    if (_chunks[city] case final cached?) return cached;
    final file = await _chunksFile(city);
    if (!await file.exists()) return const [];
    final json = jsonDecode(await file.readAsString()) as Map<String, Object?>;
    return _chunks[city] = [
      for (final c in (json['chunks']! as List).cast<Map<String, Object?>>())
        KbChunk.fromJson(c),
    ];
  }

  Future<File> _chunksFile(String city) async {
    final dir = await _directory();
    await dir.create(recursive: true);
    return File('${dir.path}/${citySlug(city)}.json');
  }

  Future<String> _indexLocation(String city) async =>
      '${(await _directory()).path}/${citySlug(city)}-v1.db';

  void _set(GuideState s) => states.value = {...states.value, s.city: s};

  /// Saves what is on the phone. [done] overrides the saved progress for cities being indexed (it
  /// is only written once those passages are on disk).
  Future<void> _save({Map<String, int> done = const {}}) async {
    final prefs = await SharedPreferences.getInstance();
    final previous = prefs.getString(_prefsKey);
    final before = previous == null
        ? <String, Map<String, Object?>>{}
        : (jsonDecode(previous) as Map<String, Object?>)
              .cast<String, Map<String, Object?>>();
    final keep = {
      for (final s in states.value.values)
        if (s.usable)
          s.city: {
            'version': s.version,
            'passages': s.passages,
            'indexed': s.status == GuideStatus.ready,
            'done': s.status == GuideStatus.ready
                ? s.passages
                : done[s.city] ??
                      (s.status == GuideStatus.indexing
                          ? (before[s.city]?['done'] ?? 0)
                          : s.done),
          },
    };
    await prefs.setString(_prefsKey, jsonEncode(keep));
  }
}
