// lib/features/me/tastes.dart
//
// What Saarthi thinks somebody likes (server intel/me/taste.py): forty tastes and habits from -1 to 1, each with its reason. The server
// learns them; the phone keeps a copy, so that Explore is put in order without internet as well.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/session/session_manager.dart';
import '../ai/assistant/chat_v2_api.dart';
import '../dev/dev_access.dart';

@immutable
class Taste {
  const Taste({
    required this.id,
    required this.title,
    required this.icon,
    required this.group,
    this.other,
    this.value = 0,
    this.theirs = false,
    this.set = false,
    this.why,
  });

  factory Taste.of(Map<String, Object?> j) => Taste(
    id: '${j['id']}',
    title: '${j['title']}',
    icon: '${j['icon']}',
    group: '${j['group']}',
    other: j['other'] as String?,
    value: (j['value'] as num?)?.toDouble() ?? 0,
    theirs: j['theirs'] == true,
    set: j['set'] == true,
    why: j['why'] as String?,
  );

  /// From here on it is a like, or a dislike below minus that.
  static const known = 0.25;

  final String id, title, icon;

  /// see | eat | way | saarthi
  final String group;

  /// What a habit is at its other end ("Slow days"); an interest has none.
  final String? other;
  final double value;

  /// Something of their own stands behind it. Else it is a first guess, which is never given as a reason.
  final bool theirs, set;
  final String? why;

  bool get clear => theirs && value.abs() >= known;

  /// "Full days", or "Slow days" at the other end. An interest keeps its name: whether it is liked shows beside it.
  String get said => value < 0 ? other ?? title : title;

  Taste at(double v) => Taste(id: id, title: title, icon: icon, group: group, other: other, value: v, theirs: true, set: true, why: 'You set this');
}

@immutable
class Tastes {
  const Tastes({this.on = false, this.may = true, this.paused = false, this.own = 0, this.sentence = '', this.rules = const [], this.all = const []});

  factory Tastes.of(Map<String, Object?> j) => Tastes(
    on: j['on'] == true,
    may: j['may'] != false,
    paused: j['paused'] == true,
    own: (j['own'] as num?)?.toInt() ?? 0,
    sentence: '${j['sentence'] ?? ''}',
    rules: [for (final r in (j['rules'] as List? ?? const []).whereType<Map>()) (icon: '${r['icon']}', text: '${r['text']}')],
    all: [for (final t in (j['tastes'] as List? ?? const []).whereType<Map>()) Taste.of(t.cast<String, Object?>())],
  );

  final bool on, may, paused;

  /// So many things they did stand behind all of it.
  final int own;
  final String sentence;

  /// What holds whatever they tap: what they eat, that there is nothing to climb.
  final List<({String icon, String text})> rules;
  final List<Taste> all;

  Taste? operator [](String id) {
    for (final t in all) {
      if (t.id == id) return t;
    }
    return null;
  }

  Tastes copy({bool? paused, List<Taste>? all}) =>
      Tastes(on: on, may: may, paused: paused ?? this.paused, own: own, sentence: sentence, rules: rules, all: all ?? this.all);
}

/// How well a place suits them, and why in a few words when something of their own says so.
typedef Suits = ({double score, String? why});

/// What a place is for, by its kind, for guides from before each place said it itself.
const _byKind = <String, List<String>>{
  'heritage': ['history'], 'religious': ['temples'], 'museum': ['museums'], 'viewpoint': ['views'], 'trek': ['treks'], 'park': ['gardens'], //
  'lake': ['water'], 'waterfall': ['falls'], 'beach': ['beaches'], 'market': ['markets'], 'shopping': ['markets'], 'zoo': ['wildlife', 'family'],
  'food': ['restaurants'], 'cafe': ['cafes'], 'nightlife': ['nightlife'],
};
const _likes = <String, String>{
  'history': 'history', 'temples': 'holy places', 'museums': 'museums', 'art': 'art and craft', 'views': 'viewpoints', 'treks': 'treks', //
  'gardens': 'gardens', 'wildlife': 'wildlife', 'water': 'lakes and boats', 'falls': 'waterfalls', 'beaches': 'beaches', 'adventure': 'adventure',
  'markets': 'markets', 'nightlife': 'evenings out', 'shows': 'shows', 'festivals': 'festivals', 'local_life': 'local life', 'photos': 'photo spots',
  'family': 'places for children', 'wellness': 'yoga and wellness', 'rides': 'scenic rides', 'street_food': 'street food',
  'restaurants': 'good restaurants', 'cafes': 'cafes',
};

/// The same sum as on the server (taste.fit): the best of what the place is for counts whole, the others a quarter, the worst dislike whole.
Suits suitsThem(Tastes? tastes, List<String> purposes, String category) {
  if (tastes == null || !tastes.on) return (score: 0, why: null);
  final parts = [
    for (final (i, id) in (purposes.isEmpty ? _byKind[category] ?? const <String>[] : purposes).indexed)
      if (tastes[id] case final t? when t.value != 0) (t, t.value * (i == 0 ? 1 : 0.7)),
  ]..sort((a, b) => b.$2.compareTo(a.$2));
  final likes = parts.where((p) => p.$2 > 0).toList(), against = parts.where((p) => p.$2 < 0);
  var score = 0.0;
  if (likes.isNotEmpty) score += likes.first.$2 + 0.25 * likes.skip(1).fold(0.0, (s, p) => s + p.$2);
  if (against.isNotEmpty) score += against.last.$2;
  final best = score <= 0 ? null : likes.where((p) => p.$2 >= Taste.known && p.$1.theirs && _likes.containsKey(p.$1.id)).firstOrNull;
  return (score: score.clamp(-1.0, 1.0), why: best == null ? null : 'You like ${_likes[best.$1.id]}');
}

class TasteStore with WidgetsBindingObserver {
  TasteStore._();

  static final instance = TasteStore._();
  static const flag = 'taste';
  static const _key = 'user.tastes_v1', _path = '/v2/me/taste', _fresh = Duration(hours: 3);

  /// Null: nothing is known yet.
  final ValueNotifier<Tastes?> now = ValueNotifier(null);

  /// For tests and drawings.
  @visibleForTesting
  Future<Object?> Function(String method, String path, {Object? body, Map<String, String>? query})? ask;

  bool _started = false;
  DateTime? _at;
  Future<void>? _running;

  void start() {
    if (_started) return;
    _started = true;
    DevAccess.instance.on.addListener(() => unawaited(refresh()));
    WidgetsBinding.instance.addObserver(this);
    SessionManager.instance.onWipe('tastes', () async {
      now.value = null;
      _at = null;
    });
    unawaited(_open());
  }

  Future<void> _open() async {
    try {
      final kept = (await SharedPreferences.getInstance()).getString(_key);
      if (kept != null && now.value == null) now.value = Tastes.of((jsonDecode(kept) as Map).cast<String, Object?>());
    } catch (e) {
      debugPrint('[tastes] kept copy: $e');
    }
    await refresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(refresh());
  }

  /// Asks the server when the last answer is some hours old. Never throws: what is kept stays.
  Future<void> refresh() async {
    if (!DevAccess.instance.has(flag)) return;
    if (_at case final at? when DateTime.now().difference(at) < _fresh) return;
    try {
      await load();
    } catch (e) {
      debugPrint('[tastes] $e');
    }
  }

  Future<void> load() => _running ??= _call('GET', _path).whenComplete(() => _running = null);

  /// [value] null: what they set is taken back, and only what they do counts again.
  Future<void> set(String id, double? value) => _call('PUT', _path, body: {'id': id, 'value': value});

  Future<void> say(String text) => _call('PUT', '$_path/said', body: {'text': text});

  Future<void> pause(bool yes) => _call('PUT', '$_path/pause', query: {'yes': '$yes'});

  /// One of them with everything that spoke for it, or all.
  Future<void> forget([String? id]) => _call('DELETE', _path, query: id == null ? null : {'id': id});

  Future<void> _call(String method, String path, {Object? body, Map<String, String>? query}) async {
    final got = await (ask ?? ChatV2Api.instance.send)(method, path, body: body, query: query);
    if (got is! Map) throw const FormatException('no page of tastes');
    final j = got.cast<String, Object?>();
    now.value = Tastes.of(j);
    _at = DateTime.now();
    unawaited(SharedPreferences.getInstance().then((p) => p.setString(_key, jsonEncode(j))));
  }
}
