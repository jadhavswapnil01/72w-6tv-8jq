// lib/features/flex/maker_taste.dart
//
// What somebody changes in the maker says what they like to see: a photo taken out for another one, colours, the templates they really
// use. It stays on this phone and goes with the account. It only tips the scale: what they ask for in words always counts more.
// Whoever pauses or deletes "What you like" in the settings means this too.
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/net/connectivity_service.dart';
import '../../core/session/session_manager.dart';
import '../ai/assistant/chat_v2_api.dart';
import '../me/tastes.dart';
import 'photo_facts.dart';
import 'photo_score.dart';
import 'telling.dart';
import 'template.dart';

class MakerTaste {
  MakerTaste._() {
    SessionManager.instance.onWipe('what they like in pictures', forget);
  }
  static final instance = MakerTaste._();

  /// Also named in the session manager, which clears it when they sign out.
  static const _key = 'flex.taste';
  static const _roles = [Role.wide, Role.person, Role.detail, Role.food, Role.road];

  /// From -1 (always taken out) to 1 (always put in).
  final _shows = <Role, double>{};

  /// How often a template was saved or shared, the latest counting most.
  final _used = <String, double>{};
  final _looks = <String, int>{};

  late final Future<void> _known = () async {
    try {
      final j = jsonDecode((await SharedPreferences.getInstance()).getString(_key) ?? '{}') as Map;
      for (final r in _roles) {
        if ((j['shows'] as Map?)?[r.name] case final num v) _shows[r] = v.toDouble();
      }
      for (final MapEntry(:key, :value) in (j['used'] as Map? ?? const {}).entries) {
        _used['$key'] = (value as num).toDouble();
      }
      for (final MapEntry(:key, :value) in (j['looks'] as Map? ?? const {}).entries) {
        _looks['$key'] = (value as num).toInt();
      }
    } catch (e) {
      debugPrint('[flex] taste: $e');
    }
  }();

  /// Asked for by the doors to the maker, so that it is there when one is opened.
  Future<void> known() => _known;

  static bool get _may => switch (TasteStore.instance.now.value) {
    final t? => t.may && !t.paused,
    null => true,
  };

  Future<void> forget() async {
    _shows.clear();
    _used.clear();
    _looks.clear();
    await (await SharedPreferences.getInstance()).remove(_key);
  }

  Future<void> _keep() async {
    await _known;
    await (await SharedPreferences.getInstance()).setString(
      _key,
      jsonEncode({
        'shows': {for (final e in _shows.entries) e.key.name: (e.value * 100).round() / 100},
        'used': {for (final e in _used.entries) e.key: (e.value * 100).round() / 100},
        'looks': _looks,
      }),
    );
  }

  /// They took [out] away and put [into] in its place.
  void swapped(PhotoFacts out, PhotoFacts into) {
    // Only what was looked at says something; a map or a free photo fills a gap.
    if (!_may || out.seen == null || into.seen == null || out.stock != null || into.stock != null || out.id == into.id) return;
    for (final r in _roles) {
      _shows[r] = ((_shows[r] ?? 0) + 0.2 * (shows(into, r) - shows(out, r))).clamp(-1.0, 1.0);
    }
    unawaited(_keep());
  }

  /// What a photo gains or loses by it: at most half of what a wish in words gives.
  double lean(PhotoFacts p) => _shows.isEmpty ? 0 : (_shows.entries.fold(0.0, (s, e) => s + e.value * shows(p, e.key)).clamp(-1.0, 1.0)) * 0.1;

  int? lookOf(String template) => _looks[template];

  /// Those they came back to stand in front, at most two; the others keep their order.
  List<Template> sorted(List<Template> all) {
    final often = [
      for (final t in all)
        if ((_used[t.id] ?? 0) >= 1.6) t,
    ]..sort((a, b) => _used[b.id]!.compareTo(_used[a.id]!));
    final front = often.take(2).toList();
    return front.isEmpty ? all : [...front, ...all.where((t) => !front.contains(t))];
  }

  /// Saved or shared. The places on it are told to our server, as the plan names them: who makes a story of a place liked it.
  /// [t] is null for a book: its pages are no templates to come back to.
  Future<void> made(Template? t, int look, Iterable<Halt> places) async {
    if (!_may) return;
    await _known;
    if (t != null) {
      _used
        ..updateAll((_, v) => v * 0.85)
        ..removeWhere((_, v) => v < 0.1)
        ..update(t.id, (v) => math.min(v + 1, 5), ifAbsent: () => 1);
      _looks[t.id] = look;
      await _keep();
    }
    if (places.isEmpty || ConnectivityService.instance.current.offline) return;
    try {
      await ChatV2Api.instance.send(
        'POST',
        '/v2/flex/made',
        body: {
          'places': [
            for (final h in places.take(12)) {'name': h.name, 'lat': ?h.lat, 'lng': ?h.lng, 'kind': ?h.kind},
          ],
        },
      );
    } catch (e) {
      debugPrint('[flex] made: $e');
    }
  }
}
