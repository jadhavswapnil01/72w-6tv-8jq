// lib/features/photo_ideas/photo_ideas.dart
//
// What to photograph at a stop, for the hour of the plan (server: intel/photo_ideas.py). Kept on the phone, so that it is also there on
// a hill without internet: opening one stop fetches the others of its day.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:shared_preferences/shared_preferences.dart';

import '../ai/assistant/chat_v2_api.dart';
import '../flex/media.dart';
import '../flex/photo_book.dart';
import '../flex/photo_score.dart';
import '../flex/telling.dart';
import '../flex/template.dart' show Role;
import '../trips/trip_plan.dart';

String? _text(Object? v) => v is String && v.trim().isNotEmpty ? v : null;
double? _num(Object? v) => v is num ? v.toDouble() : null;

/// "17:40" of the server as "5:40 pm".
String hourWords(String? hm) {
  final p = (hm ?? '').split(':');
  final h = int.tryParse(p.first), m = p.length > 1 ? int.tryParse(p[1]) : null;
  return h == null || m == null ? '' : DateFormat('h:mm a').format(DateTime(2000, 1, 1, h, m)).toLowerCase();
}

/// "17:40" as a minute of the day.
int? minuteOf(String? hm) {
  final p = (hm ?? '').split(':');
  final h = int.tryParse(p.first), m = p.length > 1 ? int.tryParse(p[1]) : null;
  return h == null || m == null ? null : h * 60 + m;
}

@immutable
class PhotoIdea {
  PhotoIdea(Map<Object?, Object?> j)
    : kind = '${j['kind']}',
      title = '${j['title']}',
      how = '${j['how']}',
      frame = '${j['frame']}',
      where = _text(j['where']),
      at = _text(j['at']),
      light = _text(j['light']),
      lightIcon = _text(j['light_icon']),
      helper = j['helper'] == true,
      solo = _text(j['solo']),
      warning = _text(j['warning']),
      lat = _num(j['lat']),
      lng = _num(j['lng']);

  /// wide, you, detail, food, people, night, road.
  final String kind;
  final String title, how, frame;
  final String? where, at, light, lightIcon, warning;

  /// Somebody has to take it; [solo] says how it goes alone.
  final bool helper;
  final String? solo;
  final double? lat, lng;

  /// Which empty place of a story it fills.
  Role? get role => switch (kind) {
    'wide' => Role.wide,
    'you' => Role.person,
    'detail' => Role.detail,
    'food' => Role.food,
    'road' => Role.road,
    _ => null,
  };
}

@immutable
class IdeaStop {
  IdeaStop(Map<Object?, Object?> j)
    : item = _text(j['item']),
      name = '${j['name'] ?? ''}',
      from = DateTime.tryParse('${j['from']}'),
      until = DateTime.tryParse('${j['until']}'),
      planned = j['planned'] == true,
      weather = switch (j['weather']) {
        final Map<Object?, Object?> w => (icon: _text(w['icon']), text: _text(w['text']), rain: (w['rain_pct'] as num?)?.toInt()),
        _ => null,
      },
      ideas = [
        for (final i in j['ideas'] as List? ?? const [])
          if (i is Map) PhotoIdea(i),
      ],
      first = switch (j['first']) {
        final Map<Object?, Object?> f => _text(f['text']),
        _ => null,
      },
      fee = _text(j['fee']),
      stay = _text(j['stay']),
      rises = minuteOf(_text(j['rises'])),
      sets = minuteOf(_text(j['sets']));

  final String? item;
  final String name;
  final DateTime? from, until;

  /// The plan names the hour; else it is the best one of such a place.
  final bool planned;
  final ({String? icon, String? text, int? rain})? weather;
  final List<PhotoIdea> ideas;

  /// What is not allowed: said before anything else.
  final String? first;
  final String? fee, stay;
  final int? rises, sets;
}

typedef Ideas = ({IdeaStop? stop, bool alone});

class PhotoIdeas {
  PhotoIdeas._();
  static final PhotoIdeas instance = PhotoIdeas._();

  static const _key = 'photo_ideas_v1', _most = 40;
  static const _fresh = Duration(hours: 3);
  final Set<String> _days = {};

  /// Changes with the hour on the plan: other light, other ideas.
  static String _of(TripItem i) => '${i.id}|${i.start ?? ''}|${i.end ?? ''}';

  Future<Map<String, Object?>> _all() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key);
      return raw == null ? {} : (jsonDecode(raw) as Map).cast<String, Object?>();
    } catch (e) {
      debugPrint('[photo ideas] kept: $e');
      return {};
    }
  }

  Future<void> _keep(Map<String, Object?> more) async {
    final all = await _all()
      ..addAll(more);
    final keys = all.keys.toList()..sort((a, b) => _at(all[b]).compareTo(_at(all[a])));
    await (await SharedPreferences.getInstance()).setString(_key, jsonEncode({for (final k in keys.take(_most)) k: all[k]}));
  }

  static int _at(Object? row) => row is Map ? (row['at'] as num?)?.toInt() ?? 0 : 0;

  static Map<String, Object?> _row(Object? stop, bool alone) => {'at': DateTime.now().millisecondsSinceEpoch, 'alone': alone, 'stop': stop};

  static Ideas? _read(Object? row) => row is Map && row['stop'] is Map ? (stop: IdeaStop(row['stop'] as Map), alone: row['alone'] == true) : null;

  /// First what the phone has kept, then the new answer. Fails only when there is neither.
  Stream<Ideas> of(TripItem item) async* {
    final row = (await _all())[_of(item)], kept = _read(row);
    if (kept != null) {
      yield kept;
      if (DateTime.now().millisecondsSinceEpoch - _at(row) < _fresh.inMilliseconds) return;
    }
    try {
      final got = await ChatV2Api.instance.send('GET', '/v2/trip/photo-ideas', query: {'item': item.id}) as Map;
      final alone = got['alone'] == true, stop = (got['stops'] as List? ?? const []).firstOrNull;
      if (stop is Map) await _keep({_of(item): _row(stop, alone)});
      yield (stop: stop is Map ? IdeaStop(stop) : null, alone: alone);
    } catch (e) {
      debugPrint('[photo ideas] $e');
      if (kept == null) rethrow;
    }
  }

  /// The stops of one day that have ideas, in the order of the plan. Fails only when nothing is kept either.
  Future<List<(TripItem, IdeaStop)>> ofDay(Iterable<TripItem> day) async {
    Object? wrong;
    await ahead(day, onError: (e) => wrong = e);
    final all = await _all();
    final out = [
      for (final i in day)
        if (_read(all[_of(i)])?.stop case final s? when s.ideas.isNotEmpty || s.first != null) (i, s),
    ];
    if (out.isEmpty && wrong != null) throw wrong!;
    return out;
  }

  /// The other stops of the same day, for later on the way.
  Future<void> ahead(Iterable<TripItem> day, {void Function(Object error)? onError}) async {
    final wire = day.map((i) => i.start?.split('T').first).nonNulls.firstOrNull;
    // Once is enough, unless a stop came in or was moved since.
    final asked = (day.map(_of).toList()..sort()).join(' ');
    if (wire == null || !_days.add(asked)) return;
    try {
      final got = await ChatV2Api.instance.send('GET', '/v2/trip/photo-ideas', query: {'day': wire}) as Map;
      final alone = got['alone'] == true, byId = {for (final i in day) i.id: i};
      await _keep({
        for (final s in got['stops'] as List? ?? const [])
          if (s is Map && byId[s['item']] != null) _of(byId[s['item']]!): _row(s, alone),
      });
    } catch (e) {
      _days.remove(asked);
      debugPrint('[photo ideas] ahead: $e');
      onError?.call(e);
    }
  }

  /// For a place that is on no plan: for this hour when they stand there ([now]), else for its best one.
  Future<Ideas> around(String name, double lat, double lng, {String? category, int? placeId, String? googleId, bool now = false}) async {
    final got =
        await ChatV2Api.instance.send(
              'GET',
              '/v2/flex/ideas',
              query: {
                'name': name,
                'lat': '$lat',
                'lng': '$lng',
                if (now) 'at': wireTime(DateTime.now()),
                'category': ?category,
                if (placeId != null) 'place_id': '$placeId',
                'gid': ?googleId,
              },
            )
            as Map;
    final stop = (got['stops'] as List? ?? const []).firstOrNull;
    return (stop: stop is Map ? IdeaStop(stop) : null, alone: got['alone'] == true);
  }
}

/// Which kinds of photo the story of this trip still lacks. Nobody is asked for anything here: without the permission, or before there
/// are photos, it is empty.
Future<Set<Role>> stillMissing(Telling trip) async {
  try {
    final may = await Media.access();
    if (!may.all && !may.some) return const {};
    final photos = await PhotoBook.instance.look(await PhotoBook.instance.read(trip), most: 24, budget: const Duration(seconds: 6));
    if (photos.length < 3) return const {};
    return {
      for (final r in const [Role.wide, Role.person, Role.detail, Role.food])
        if (!photos.any((p) => shows(p, r) >= 0.6)) r,
    };
  } catch (e) {
    debugPrint('[photo ideas] missing: $e');
    return const {};
  }
}
