// lib/features/flex/photo_book.dart
//
// The phone's own book of the photos of trips: one row a photo with everything its file says, where on the trip it belongs and what
// was seen on it. Read once, and again only when a file changed. It never leaves the phone and goes with the account.
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../../core/location/geo.dart';
import '../../core/session/session_manager.dart';
import 'media.dart';
import 'photo_facts.dart';
import 'photo_finder.dart';
import 'small_eyes.dart';
import 'telling.dart';

class PhotoBook {
  PhotoBook._() {
    SessionManager.instance.onWipe('photo book', forget);
  }
  static final instance = PhotoBook._();

  Future<Database>? _db;

  Future<Database> _open() => _db ??= () async {
    return openDatabase(
      p.join(await getDatabasesPath(), 'photo_book.db'),
      version: 1,
      onCreate: (db, _) async {
        await db.execute(
          'CREATE TABLE photos (id INTEGER PRIMARY KEY, changed INTEGER NOT NULL, taken INTEGER NOT NULL, facts TEXT NOT NULL, seen TEXT, used INTEGER NOT NULL DEFAULT 0)',
        );
        await db.execute('CREATE INDEX photos_taken ON photos (taken)');
      },
    );
  }();

  Future<void> forget() async {
    final open = _db;
    _db = null;
    try {
      await (await open)?.close();
      await deleteDatabase(p.join(await getDatabasesPath(), 'photo_book.db'));
    } catch (e) {
      debugPrint('[photo book] forget: $e');
    }
  }

  /// The photos of the days of [t], each tied to the place it was taken at. New files are read; what was read before is only looked up.
  Future<List<PhotoFacts>> read(Telling t, {void Function(int done, int of)? onStep}) async {
    if (t.from == null) return const [];
    final from = DateTime(t.from!.year, t.from!.month, t.from!.day), last = t.until ?? t.from!;
    // A long evening still belongs to the last day.
    final until = DateTime(last.year, last.month, last.day + 1, 4);
    final listed = await Media.list(from, until), db = await _open();
    final kept = {
      for (final r in await db.query(
        'photos',
        where: 'taken BETWEEN ? AND ?',
        whereArgs: [from.millisecondsSinceEpoch - 86400000, until.millisecondsSinceEpoch + 86400000],
      ))
        r['id']! as int: r,
    };
    final out = <PhotoFacts>[], fresh = <Map<String, Object?>>[];
    for (final m in listed) {
      final r = kept[(m['id']! as num).toInt()];
      if (r != null && r['changed'] == ((m['changed'] as num?)?.toInt() ?? 0)) {
        out.add(_of(r).copyWith(liked: m['liked'] == true));
      } else {
        fresh.add(m);
      }
    }
    onStep?.call(out.length, listed.length);
    // A few at a time: reading a file is quick, but there may be hundreds.
    for (var i = 0; i < fresh.length; i += 6) {
      final group = fresh.sublist(i, math.min(i + 6, fresh.length));
      final got = await Future.wait([
        for (final m in group)
          Media.facts('${m['uri']}', film: m['film'] == true).catchError((Object e) {
            debugPrint('[photo book] ${m['id']}: $e');
            return const <String, Object?>{};
          }),
      ]);
      final batch = db.batch();
      for (final (k, m) in group.indexed) {
        final f = PhotoFacts.read(m, got[k]);
        out.add(f);
        batch.insert('photos', {
          'id': f.id,
          'changed': f.changed,
          'taken': f.taken.millisecondsSinceEpoch,
          'facts': jsonEncode(f.toJson()),
          'seen': null,
          'used': kept[f.id]?['used'] ?? 0,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      await batch.commit(noResult: true);
      onStep?.call(out.length, listed.length);
    }
    // What is no longer on the phone, or no longer shown to us, is forgotten here too.
    final there = {for (final m in listed) (m['id']! as num).toInt()};
    final gone = [
      for (final MapEntry(key: id, value: r) in kept.entries)
        if (!there.contains(id) && (r['taken']! as int) >= from.millisecondsSinceEpoch && (r['taken']! as int) <= until.millisecondsSinceEpoch) id,
    ];
    if (gone.isNotEmpty) await db.delete('photos', where: 'id IN (${gone.join(',')})');
    return placed(out, t)..sort((a, b) => a.at.compareTo(b.at));
  }

  static PhotoFacts _of(Map<String, Object?> r) => PhotoFacts.fromJson((jsonDecode(r['facts']! as String) as Map).cast<String, Object?>()).copyWith(
    seen: r['seen'] == null ? null : Seen.fromJson((jsonDecode(r['seen']! as String) as Map).cast<String, Object?>()),
    used: r['used'] as int?,
  );

  /// Looks at up to [most] photos that were not looked at yet, for at most [budget]. Gives [all] back with what was seen.
  Future<List<PhotoFacts>> look(
    List<PhotoFacts> all, {
    int most = 40,
    Duration? budget,
    void Function(int done, int of)? onStep,
    void Function(PhotoFacts)? onSeen,
    bool Function()? stop,
  }) async {
    unawaited(SmallEyes.instance.want());
    // Nobody waits long for it: without it the photos are chosen by the plain facts, and looked at again another time.
    final eyes = await SmallEyes.instance.open().timeout(const Duration(seconds: 4), onTimeout: () => false);
    final todo = [
      for (final f in worthALook(all, all.length))
        if (f.seen == null || !f.seen!.whole || (eyes && f.seen!.kinds == null)) f,
    ].take(most).toList();
    if (todo.isEmpty) return all;
    final seen = <int, Seen>{}, clock = Stopwatch()..start(), db = await _open();
    var next = 0;
    // Two at a time: one is read from storage while the other is looked at.
    Future<void> worker() async {
      while (next < todo.length && !(stop?.call() ?? false) && (budget == null || clock.elapsed < budget)) {
        final f = todo[next++];
        try {
          final s = await lookAt(f, eyes: eyes);
          if (s == null) continue;
          seen[f.id] = s;
          await db.update('photos', {'seen': jsonEncode(s.toJson())}, where: 'id = ?', whereArgs: [f.id]);
          onSeen?.call(f.copyWith(seen: s));
        } catch (e) {
          debugPrint('[photo book] look ${f.id}: $e');
        }
        onStep?.call(seen.length, todo.length);
      }
    }

    await Future.wait([worker(), worker()]);
    return [for (final f in all) seen[f.id] == null ? f : f.copyWith(seen: seen[f.id])];
  }

  /// One photo, by all that is on the phone to look with. [eyes]: the small model is open.
  static Future<Seen?> lookAt(PhotoFacts f, {required bool eyes}) async {
    if (eyes) SmallEyes.instance.stay();
    final got = await Media.look(f.uri, film: f.film, at: f.length ~/ 3);
    if (got == null) return null;
    final s = Seen.fromJson(got);
    return switch (got['like']) {
      final Float32List v when eyes => s.of(SmallEyes.instance.kinds(v)),
      _ => s,
    };
  }

  /// They stand in something that was saved or shared.
  Future<void> usedNow(Iterable<int> ids) async {
    if (ids.isEmpty) return;
    await (await _open()).rawUpdate('UPDATE photos SET used = used + 1 WHERE id IN (${ids.join(',')})');
  }
}

/// Ties each photo to the place it was taken at: by what the camera wrote down, else by where the trip was at that minute.
List<PhotoFacts> placed(List<PhotoFacts> photos, Telling t) {
  final halts = [
    for (final h in [...t.halts, ...t.passing])
      if (h.at != null) h,
  ]..sort((a, b) => a.at!.compareTo(b.at!));
  if (halts.isEmpty) return photos;
  final off = clocksOff(photos, halts);
  final out = <PhotoFacts>[];
  for (final f in photos) {
    final wrong = off[f.camera ?? ''] ?? Duration.zero, at = f.taken.add(wrong);
    Halt? best;
    if (f.placeBy == PlaceBy.measured) {
      var near = 700.0;
      for (final h in t.halts) {
        if (!h.placed) continue;
        // Two places close together: the one they were at then.
        final d = distanceM(f.lat!, f.lng!, h.lat!, h.lng!) + (h.at == null ? 0 : math.min(200, at.difference(h.at!).inMinutes.abs() * 0.8));
        if (d < near) (near, best) = (d, h);
      }
      out.add(f.copyWith(clockOff: wrong, item: () => best?.item, town: best?.town ?? _townAt(halts, at)));
      continue;
    }
    for (final h in halts) {
      if (!h.at!.isAfter(at.add(const Duration(minutes: 12)))) best = h;
    }
    // Three hours after the last place they are somewhere else.
    final until = best?.until ?? best?.at?.add(const Duration(hours: 3));
    if (best != null && (at.isAfter(until!.add(const Duration(minutes: 20))) || at.day != best.at!.day)) best = null;
    out.add(
      f.copyWith(
        clockOff: wrong,
        item: () => best?.item,
        town: best?.town ?? _townAt(halts, at),
        lat: best?.lat,
        lng: best?.lng,
        placeBy: best?.lat == null ? PlaceBy.unknown : PlaceBy.workedOut,
      ),
    );
  }
  return out;
}

String? _townAt(List<Halt> halts, DateTime at) {
  final day = [
    for (final h in halts)
      if (h.at!.day == at.day && h.at!.month == at.month) h,
  ];
  return day.isEmpty ? null : day.map((h) => h.town).nonNulls.firstOrNull;
}

/// A camera whose clock is wrong is wrong by the same hours on every photo. Told from photos whose place is measured: at the places of
/// the plan, but all of them early or late by about the same.
Map<String, Duration> clocksOff(List<PhotoFacts> photos, List<Halt> halts) {
  final by = <String, List<int>>{};
  for (final f in photos) {
    if (f.placeBy != PlaceBy.measured) continue;
    for (final h in halts) {
      if (h.placed && distanceM(f.lat!, f.lng!, h.lat!, h.lng!) < 250) {
        by.putIfAbsent(f.camera ?? '', () => []).add(h.at!.difference(f.taken).inMinutes);
      }
    }
  }
  final out = <String, Duration>{};
  for (final MapEntry(key: camera, value: gaps) in by.entries) {
    if (gaps.length < 6) continue;
    gaps.sort();
    final mid = gaps[gaps.length ~/ 2], spread = gaps.map((g) => (g - mid).abs()).toList()..sort();
    // Whole or half hours, clearly off, and most of them agree. A visit itself takes an hour, so less than two says nothing.
    if (mid.abs() < 120 || spread[(spread.length * 0.7).floor()] > 75) continue;
    out[camera] = Duration(minutes: (mid / 30).round() * 30);
  }
  return out;
}
