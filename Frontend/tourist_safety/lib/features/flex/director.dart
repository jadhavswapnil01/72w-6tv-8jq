// lib/features/flex/director.dart
//
// Words about photos for the server, never a photo: how many there are of each place (so that the chat knows what a wish can be made
// of), and for "The best" a line on each, out of which it makes three ways to tell the trip.
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../../core/net/connectivity_service.dart';
import '../ai/assistant/chat_v2_api.dart';
import 'photo_facts.dart';
import 'photo_finder.dart';
import 'photo_score.dart';
import 'telling.dart';
import 'template.dart';
import 'wish.dart';

/// One way to tell it.
@immutable
class Cut {
  const Cut(this.style, this.photos, {this.title = '', this.words = '', this.idea = ''});

  final String style, title, words, idea;

  /// In the order they are shown.
  final List<PhotoFacts> photos;
}

abstract final class Director {
  static bool _golden(PhotoFacts p) {
    final h = p.at.hour + p.at.minute / 60;
    return (p.seen?.warm ?? 0) > 0.3 && (h > 5 && h < 8.2 || h > 16.4 && h < 19.2);
  }

  static List<Face> _faces(PhotoFacts p) => [...?p.seen?.faces?.where((f) => f.height > 0.05)];

  // What there is ----------------------------------------------------------------------------------------------------------------------

  static final _told = <String, String>{};

  /// Tells the server the counts of these days, once for the same ones. Failing costs nothing: the chat then only knows less.
  static Future<void> count(Telling t, List<PhotoFacts> photos) async {
    final trip = t.trip, own = mayUse(photos).where((p) => p.id > 0);
    if (trip == null || own.isEmpty) return;
    final by = <String?, Map<String, int>>{for (final h in t.halts) h.item: {}};
    for (final p in own) {
      final n = by.putIfAbsent(p.item, () => {});
      void add(String k, bool yes) => yes ? n[k] = (n[k] ?? 0) + 1 : null;
      add(p.film ? 'films' : 'photos', true);
      add('good', quality(p) > 0.62);
      add('golden', _golden(p));
      if (p.seen?.whole ?? false) {
        for (final (k, r) in const [
          ('people', Role.person),
          ('views', Role.wide),
          ('food', Role.food),
          ('details', Role.detail),
          ('road', Role.road),
        ]) {
          add(k, shows(p, r) > 0.6);
        }
      }
    }
    final stops = [
      for (final MapEntry(key: item, value: n) in by.entries)
        if (item != null || t.halts.length > 1) {'item': ?item, ...n},
    ];
    if (_told[trip] == '$stops') return;
    _told[trip] = '$stops';
    try {
      await ChatV2Api.instance.send('PUT', '/v2/flex/photos', body: {'trip': trip, 'stops': stops});
    } catch (e) {
      _told.remove(trip);
      debugPrint('[flex] counts: $e');
    }
  }

  // Three ways to tell it --------------------------------------------------------------------------------------------------------------

  /// The surest words first; what a photo is judged by here anyway needs no name.
  static List<String> _seen(PhotoFacts p) {
    final all = [...?p.seen?.labels?.entries.where((e) => e.value > 0.6)]..sort((a, b) => b.value.compareTo(a.value));
    return {
      for (final e in [...?p.seen?.kinds?.entries])
        if (e.value > 0.5) e.key.name,
      for (final e in all.take(5)) e.key,
    }.toList();
  }

  /// Out of what [can] be filled, each with its places for photos. Empty when it cannot be reached: then the phone's own choice stands.
  static Future<List<Cut>> plan(Wish w, Telling t, List<PhotoFacts> photos, List<(Template, int)> can) async {
    if (ConnectivityService.instance.current.offline) return const [];
    // Of every place and hour the good ones; near-twins say nothing new.
    final some = <PhotoFacts>[];
    for (final p in worthALook(photos, photos.length).where(w.may)) {
      if (some.length >= 90) break;
      if (quality(p) > 0.35 && !some.any((o) => twins(o, p))) some.add(p);
    }
    if (some.length < 3) return const [];
    some.sort((a, b) => a.at.compareTo(b.at));
    final names = {for (final h in t.halts) h.item};
    try {
      final got = await ChatV2Api.instance.send(
        'POST',
        '/v2/flex/plan',
        patience: const Duration(seconds: 50),
        body: {
          'kind': w.kind,
          'label': t.title,
          'when': t.when,
          'seconds': ?w.seconds?.round(),
          'style': ?w.style,
          'mood': ?w.mood?.name,
          'people': w.people.name,
          'focus': ?w.focus?.name,
          'title': ?w.title,
          'words': ?w.words,
          'stops': [
            for (final h in t.halts.where((h) => h.item != null).take(60)) {'item': h.item, 'name': h.name, 'town': ?h.town},
          ],
          'photos': [
            for (final (n, p) in some.indexed)
              {
                'n': n,
                if (names.contains(p.item)) 'item': ?p.item,
                'at': DateFormat('E HH:mm').format(p.at),
                'shows': _seen(p),
                'people': _faces(p).length,
                'smile': _faces(p).any((f) => (f.smile ?? 0) > 0.6),
                'golden': _golden(p),
                'upright': p.shape < 1,
                'film': p.film,
                'good': (quality(p) * 100).round(),
              },
          ],
          'canvases': [
            for (final (c, n) in can) {'id': c.id, 'photos': n},
          ],
        },
      );
      final all = got is Map ? got['versions'] as List? ?? const [] : const [];
      return [
        for (final v in all.whereType<Map>())
          if (can.any((c) => c.$1.id == v['style']))
            Cut(
              '${v['style']}',
              [
                for (final n in v['photos'] as List? ?? const [])
                  if (n is num && n >= 0 && n < some.length) some[n.toInt()],
              ],
              title: '${v['title'] ?? ''}',
              words: '${v['words'] ?? ''}',
              idea: '${v['idea'] ?? ''}',
            ),
      ];
    } catch (e) {
      debugPrint('[flex] plan: $e');
      return const [];
    }
  }
}
