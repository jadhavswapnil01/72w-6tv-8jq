// lib/features/ai/rag/guide_vectors.dart
//
// The guides on the phone, searched by meaning. The server cuts each guide into statements that stand by themselves and files them with
// EmbeddingGemma 2 (Backend/server/intel/kb/vectors.py, `/v2/cities/{id}/kb/vectors`). The phone files only the question, with the same model,
// and compares it with them: "shimla mein thand hai kya" finds "10 to 15 degrees in the early morning". How to choose among them was
// measured on 119 questions in four languages (docs/superpowers/specs, "Saarthi knows your journey", section 31).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart' show EmbeddingInput, EmbeddingInputTooLongException, EmbeddingModel, FlutterEdgeAi, TaskType;

import '../engine/edge_ai_runtime.dart';
import '../engine/model_lifecycle.dart';
import '../models/model_download_manager.dart';
import 'city_guides_service.dart';

/// One statement of a guide.
@immutable
class GuideNote {
  const GuideNote({
    required this.cityId,
    required this.town,
    required this.head,
    required this.part,
    required this.text,
    this.place,
    this.trust = 0,
    this.seen,
    this.vary = false,
    this.of = const [],
    this.asked = false,
    this.score = 0,
  });

  /// 0 for what holds all over India ([everywhere]).
  final int cityId;
  final String town;

  /// The place or the part of the guide it is about: "Doddabetta", "When to go".
  final String head;

  /// `when_to_go`, `tickets`, `kinds` ...
  final String part;
  final String text;
  final int? place;

  /// 3 official, 2 from more than one source, 1 written from them, 0 said by one.
  final int trust;

  /// Year and month of what it was read in.
  final String? seen;

  /// The sources say different things.
  final bool vary;

  /// The places a list names.
  final List<int> of;

  /// Filed under a question people ask for it, not under its own words.
  final bool asked;

  /// How close it is to what was asked.
  final double score;

  /// It names places of a kind, which are better shown than read.
  bool get list => of.length > 2 && part != 'where';

  GuideNote at(double score) => GuideNote(
    cityId: cityId,
    town: town,
    head: head,
    part: part,
    text: text,
    place: place,
    trust: trust,
    seen: seen,
    vary: vary,
    of: of,
    asked: asked,
    score: score,
  );
}

/// The file of what a traveller needs to know wherever in India they are: health, law, trains, money (Backend/server/intel/kb/basics.py).
const everywhere = 0;

/// The vector file of one guide.
class GuideVectors {
  GuideVectors._(this.cityId, this.town, this.dims, this.notes, this._rows, this._long);

  /// [bytes] as they were downloaded, packed or not. Throws [FormatException] for anything that is no such file.
  factory GuideVectors.read(Uint8List bytes) {
    if (bytes.length > 2 && bytes[0] == 0x1f && bytes[1] == 0x8b) bytes = Uint8List.fromList(gzip.decode(bytes));
    final j = jsonDecode(utf8.decode(bytes));
    if (j is! Map || j['format'] != 1 || j['model'] != meaningModel) throw const FormatException('not a guide vector file');
    final city = j['city'] as Map, id = (city['id'] as num).toInt(), town = '${city['name']}';
    final heads = (j['heads'] as List).cast<String>(), parts = (j['parts'] as List).cast<String>(), dims = (j['dims'] as num).toInt();
    final rows = Int8List.sublistView(base64Decode(j['vectors'] as String));
    final units = j['units'] as List;
    if (rows.length != units.length * dims) throw const FormatException('the numbers do not fit the statements');
    final long = Float32List(units.length);
    for (var i = 0; i < units.length; i++) {
      var sum = 0;
      for (var k = i * dims; k < (i + 1) * dims; k++) {
        sum += rows[k] * rows[k];
      }
      long[i] = sum == 0 ? 1 : math.sqrt(sum);
    }
    return GuideVectors._(id, town, dims, [
      for (final u in units.cast<List<Object?>>())
        GuideNote(
          cityId: id,
          town: town,
          text: u[0]! as String,
          head: heads[u[1]! as int],
          part: parts[u[2]! as int],
          place: u[3] as int?,
          trust: u[4]! as int,
          seen: u[5] as String?,
          vary: u[6] == 1,
          of: u.length > 7 ? (u[7]! as List).cast<int>() : const [],
          asked: u.length > 8,
        ),
    ], rows, long);
  }

  static const meaningModel = 'embeddinggemma-2-text-270m';

  final int cityId;
  final String town;
  final int dims;
  final List<GuideNote> notes;
  final Int8List _rows;
  final Float32List _long;

  /// How close each statement is to [question] (its first [dims] numbers, of length 1).
  Float32List scores(Float32List question) {
    final out = Float32List(notes.length);
    for (var i = 0, k = 0; i < notes.length; i++) {
      var sum = 0.0;
      for (var d = 0; d < dims; d++, k++) {
        sum += _rows[k] * question[d];
      }
      out[i] = sum / _long[i];
    }
    return out;
  }
}

/// What the guides say to a question.
@immutable
class GuideFound {
  const GuideFound(this.notes, {required this.sure, this.named = const {}});

  /// Closest first; empty when no guide here knows.
  final List<GuideNote> notes;

  /// The first ones answer it, and are not only about the same place.
  final bool sure;

  /// The sight they named.
  final Set<int> named;

  static const nothing = GuideFound([], sure: false);

  /// What is shown without a model: the closest three, which hold the answer more often than the first alone. Places of a
  /// kind are a card of their own ([places]).
  List<GuideNote> get said {
    if (notes.isEmpty) return const [];
    final first = notes.first;
    if (first.list) return const [];
    return [
      for (final n in notes)
        if (!n.list && n.cityId == first.cityId && n.score >= first.score - 0.035 && !_another(n)) n,
    ].take(3).toList();
  }

  /// Who built this temple is not answered by who made the statue in the next town.
  bool _another(GuideNote n) => named.contains(notes.first.place) && n.place != null && !named.contains(n.place);

  /// Places of a kind that fit about as well as the closest statement.
  GuideNote? get places => notes
      .takeWhile((n) => n.score >= notes.first.score - 0.015)
      .where((n) => n.list && n.cityId == notes.first.cityId)
      .firstOrNull;

  /// What else they say about it, for who wants to read on.
  List<GuideNote> get further {
    if (notes.isEmpty) return const [];
    final shown = {for (final n in said) n.text, ?places?.text};
    return [
      for (final n in notes)
        if (!n.list && !shown.contains(n.text) && n.score >= notes.first.score - 0.06) n,
    ].take(6).toList();
  }

  /// As the model reads them, whole statements only, within [letters].
  String forModel(int letters) {
    final out = StringBuffer();
    for (final n in notes) {
      if (_another(n)) continue;
      final line = '- ${n.head == n.town ? n.town : '${n.town}, ${n.head}'}: ${n.text}${n.vary ? ' (sources differ)' : ''}\n';
      if (out.length + line.length > letters && out.isNotEmpty) break;
      out.write(line);
    }
    return out.toString().trimRight();
  }
}

/// Below this, a guide says nothing about it ("tell me a joke" comes to 0.70). A town they neither named nor are in nor go to has to fit better.
/// What holds everywhere is meant for so many questions that it has to fit better still.
const _knows = 0.74, _elsewhere = 0.76, _generally = 0.78;

/// From here on it is an answer by itself. Below, it may be about the right place and still not say what was asked ("are dogs allowed
/// in the park"): of 159 questions every such one lay under 0.825.
const _sure = 0.83;

/// Two questions lie closer together than a question and its answer. Of 80 questions nothing that should not be answered came over 0.795 here.
const _knowsAsked = 0.8, _sureAsked = 0.84, _asked = 0.05;

/// A better source wins between two that fit alike.
const _trust = 0.004;

final _word = RegExp(r'[\p{L}\p{M}]{4,}|\bmay\b|\d[\d.,:]*', unicode: true);

/// A number, a day, a month, a "not": with another one of these it is another statement, however alike the rest is.
final _decides = RegExp(r'^(?:\d|(?:mon|tues|wednes|thurs|fri|satur|sun)days?$|jan|feb|mar(?:ch)?$|apr|may$|june?$|july?$|aug|sept|oct|nov|dec|never$|without$|except$|closed?$|open$)');

/// Whether [b] says in nearly the same words what [a] has said.
bool _again(Set<String> a, Set<String> b) {
  if (b.any((w) => _decides.hasMatch(w) && !a.contains(w))) return false;
  final less = math.min(a.length, b.length);
  return less > 2 && a.intersection(b).length >= less * 0.75;
}

/// The closest statements of [files] to [question]; what holds [everywhere] may always answer. [only]: the towns they named. [here] and [ahead]: where they are and where their trip goes;
/// [places]: the sight they named; [beside]: whether a statement speaks of something else after all.
GuideFound closest(
  Float32List question,
  List<GuideVectors> files, {
  Set<int> only = const {},
  Set<int> here = const {},
  Set<int> ahead = const {},
  Set<int> places = const {},
  bool Function(String text)? beside,
  int most = 12,
}) {
  final hits = <GuideNote>[], fits = <String>{};
  for (final f in files) {
    if (only.isNotEmpty && !only.contains(f.cityId) && f.cityId != everywhere) continue;
    final near = here.contains(f.cityId) ? 0.03 : ahead.contains(f.cityId) ? 0.015 : 0.0;
    final least = f.cityId == everywhere ? _generally : only.isNotEmpty || near > 0 ? _knows : _elsewhere;
    final s = f.scores(question);
    for (var i = 0; i < s.length; i++) {
      final n = f.notes[i], about = n.place != null && places.contains(n.place);
      if (s[i] < (n.asked ? _knowsAsked : about ? _knows : least)) continue;
      hits.add(n.at(s[i] + near + n.trust * _trust + (about ? 0.05 : 0) - (n.asked ? _asked : 0) - (beside != null && beside(n.text) ? 0.03 : 0)));
      if (s[i] >= (n.asked ? _sureAsked : _sure)) fits.add(n.text);
    }
  }
  if (hits.isEmpty) return GuideFound.nothing;
  hits.sort((a, b) => b.score.compareTo(a.score));
  final best = hits.first.score, kept = <GuideNote>[], said = <Set<String>>[];
  for (final h in hits.takeWhile((h) => h.score >= best - 0.08)) {
    if (kept.length == most) break;
    // Two sources of a guide, or the guides of a town and of the village beside it, often say the same.
    final words = {for (final m in _word.allMatches(h.text.toLowerCase())) m[0]!};
    if (kept.any((k) => k.text == h.text) || !h.list && said.any((s) => _again(s, words))) continue;
    kept.add(h);
    if (!h.list) said.add(words);
  }
  return GuideFound(kept, sure: fits.contains(hits.first.text), named: places); // how well it fits, not where they are
}

/// A question as numbers, on this phone. The model (165 MB) is opened when it is needed and put away after a while.
class QuestionNumbers {
  QuestionNumbers._();

  static final instance = QuestionNumbers._();

  Future<EmbeddingModel>? _model;
  (String, Float32List)? _last;

  Future<bool> ready() async {
    try {
      await ModelDownloadManager.instance.initialize();
      return await CityGuidesService.embedderReady();
    } catch (e) {
      debugPrint('[guides] meaning model: $e');
      return false;
    }
  }

  /// Opens it before the first question: that takes a slow phone some seconds.
  Future<void> warm() async {
    if (await ready()) await _open();
  }

  Future<EmbeddingModel?> _open() async {
    final watch = Stopwatch()..start(), fresh = _model == null;
    try {
      final m = await (_model ??= () async {
        await EdgeAiRuntime.ensureInitialized();
        return FlutterEdgeAi.getActiveEmbedder();
      }());
      if (fresh) debugPrint('[guides] meaning model open in ${watch.elapsedMilliseconds} ms');
      ModelLifecycle.instance.opened(this, close);
      return m;
    } catch (e) {
      debugPrint('[guides] meaning model did not open: $e');
      _model = null;
      return null;
    }
  }

  /// The first [dims] numbers of a [text] that questions are to find later; null like [of]. A text too long for the model is cut.
  Future<Float32List?> ofText(String text, int dims) async {
    var filed = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (filed.isEmpty || !await ready()) return null;
    final m = await _open();
    if (m == null) return null;
    for (var i = 0; i < 3; i++) {
      try {
        return unit(await m.embed(EmbeddingInput.text(filed), taskType: TaskType.retrievalDocument), dims);
      } on EmbeddingInputTooLongException {
        filed = filed.substring(0, filed.length ~/ 2);
      } catch (e) {
        debugPrint('[guides] text not filed: $e');
        return null;
      }
    }
    return null;
  }

  /// The first [dims] numbers of [question], of length 1; null when the model is not on the phone or failed.
  Future<Float32List?> of(String question, int dims) async {
    final asked = question.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (asked.isEmpty) return null;
    if (_last case (final q, final v) when q == asked && v.length == dims) return v;
    if (!await ready()) return null;
    final m = await _open();
    if (m == null) return null;
    final watch = Stopwatch()..start();
    try {
      // Of a long pasted text the beginning and the end: that is where the question stands.
      final short = asked.length > 600 ? '${asked.substring(0, 300)} ${asked.substring(asked.length - 300)}' : asked;
      final all = await m.embed(EmbeddingInput.text(short), taskType: TaskType.retrievalQuery);
      final v = unit(all, dims);
      debugPrint('[guides] question filed in ${watch.elapsedMilliseconds} ms');
      if (v != null) _last = (asked, v);
      return v;
    } catch (e) {
      debugPrint('[guides] question not filed: $e');
      await close();
      return null;
    }
  }

  @visibleForTesting
  static Float32List? unit(List<double> all, int dims) {
    if (all.length < dims) return null;
    var sum = 0.0;
    for (var i = 0; i < dims; i++) {
      sum += all[i] * all[i];
    }
    if (sum <= 0 || !sum.isFinite) return null;
    final long = math.sqrt(sum);
    return Float32List.fromList([for (var i = 0; i < dims; i++) all[i] / long]);
  }

  Future<void> close() async {
    final m = _model;
    _model = null;
    ModelLifecycle.instance.closed(this);
    try {
      await (await m)?.close();
    } catch (e) {
      debugPrint('[guides] meaning model not closed: $e');
    }
  }
}

/// All vector files on the phone, read once.
class GuideNotes {
  GuideNotes({Future<Map<int, String>> Function()? stamps, Future<File> Function(int cityId)? file, this.numbers})
    : _stamps = stamps ?? CityGuidesService.instance.vectorStamps,
      _file = file ?? CityGuidesService.instance.vectorFile;

  static final instance = GuideNotes();

  final Future<Map<int, String>> Function() _stamps;
  final Future<File> Function(int cityId) _file;

  /// In tests: what stands for the meaning model.
  final Future<Float32List?> Function(String question, int dims)? numbers;
  final _read = <int, (String, GuideVectors)>{};

  Future<List<GuideVectors>> files() async {
    final stamps = await _stamps();
    _read.removeWhere((id, v) => stamps[id] != v.$1);
    for (final MapEntry(key: id, value: stamp) in stamps.entries) {
      if (_read.containsKey(id)) continue;
      try {
        _read[id] = (stamp, await compute(GuideVectors.read, await (await _file(id)).readAsBytes()));
      } catch (e) {
        debugPrint('[guides] vectors of $id unreadable: $e');
      }
    }
    return [for (final (_, v) in _read.values) v];
  }

  /// Opened before the first question comes, where there is something to search.
  Future<void> warm() async {
    if ((await files()).isNotEmpty) await QuestionNumbers.instance.warm();
  }

  /// Null when the guides cannot be searched by meaning on this phone (yet).
  Future<GuideFound?> find(
    String question, {
    Set<int> only = const {},
    Set<int> here = const {},
    Set<int> ahead = const {},
    Set<int> places = const {},
    bool Function(String text)? beside,
    int most = 12,
  }) async {
    final all = await files();
    if (all.isEmpty) return null;
    final q = await (numbers ?? QuestionNumbers.instance.of)(question, all.first.dims);
    if (q == null) return null;
    final watch = Stopwatch()..start();
    // They named a town whose guide has no file yet: another town's words are no answer.
    if (only.isNotEmpty && !all.any((f) => only.contains(f.cityId))) {
      final general = closest(q, [for (final f in all) if (f.cityId == everywhere) f]);
      return general.sure ? general : null;
    }
    final found = closest(
      q,
      [for (final f in all) if (f.dims == q.length) f],
      only: only,
      here: here,
      ahead: ahead,
      places: places,
      beside: beside,
      most: most,
    );
    debugPrint(
      '[guides] ${found.notes.length} statements in ${watch.elapsedMilliseconds} ms'
      '${found.notes.isEmpty ? '' : ', closest ${found.notes.first.score.toStringAsFixed(3)}'}',
    );
    return found;
  }
}
