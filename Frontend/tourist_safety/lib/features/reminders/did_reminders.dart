// lib/features/reminders/did_reminders.dart
//
// A reminder the traveller asked Saarthi for in chat arrives as a `did` card: it is set when the card arrives, not when
// it is tapped, and the card shows it with Undo. Once per card, even when the card arrives twice.
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/location/geo.dart';
import 'place_reminders.dart';
import 'time_reminders.dart';

class DidReminders {
  DidReminders._();
  static final instance = DidReminders._();

  static const prefsKey = 'did_cards';
  static const _max = 60;

  /// Card uid to the id of its reminder.
  final ids = ValueNotifier<Map<String, String>>(const {});

  /// Card uid to why it could not be set.
  final failed = ValueNotifier<Map<String, String>>(const {});

  Future<void> _queue = Future<void>.value();
  bool _loaded = false;

  static String uidOf(Map<String, Object?> card) => '${card['uid'] ?? card['id'] ?? ''}';

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final raw = (await SharedPreferences.getInstance()).getString(prefsKey);
      if (raw != null) ids.value = {...(jsonDecode(raw) as Map).cast<String, String>(), ...ids.value};
    } catch (e) {
      debugPrint('[reminders] cards: $e');
    }
  }

  /// Sets the reminder of [card]; with [again], also after it was undone. One card after the other.
  Future<void> carryOut(Map<String, Object?> card, {bool again = false}) =>
      _queue = _queue.then((_) => _carryOut(card, again)).catchError((Object e) {
        debugPrint('[reminders] card not carried out: $e');
        _fail(uidOf(card), 'It was not saved. Try again.');
      });

  Future<void> _carryOut(Map<String, Object?> card, bool again) async {
    final uid = uidOf(card);
    if (uid.isEmpty) return;
    await load();
    if (ids.value.containsKey(uid) && !again) return;
    if (failed.value.containsKey(uid)) failed.value = {...failed.value}..remove(uid);
    final id = card['kind'] == 'place_reminder' ? await _place(uid, card) : await _time(uid, card);
    if (id == null) return;
    final all = {...ids.value}..remove(uid);
    while (all.length >= _max) {
      all.remove(all.keys.first);
    }
    ids.value = {...all, uid: id};
    await (await SharedPreferences.getInstance()).setString(prefsKey, jsonEncode(ids.value));
  }

  Future<String?> _place(String uid, Map<String, Object?> card) async {
    final lat = (card['lat'] as num?)?.toDouble(), lng = (card['lng'] as num?)?.toDouble();
    if (lat == null || lng == null) return _fail(uid, 'Saarthi did not get the place. Set it on the Reminders page.');
    final note = '${card['note'] ?? ''}'.trim();
    final places = PlaceReminders.instance;
    await places.load();
    // The same answer asked for twice (a retry, "are you sure?") is still one reminder.
    for (final r in places.state.value.reminders) {
      if (r.note.trim().toLowerCase() == note.toLowerCase() && distanceM(r.lat, r.lon, lat, lng) < 300) return r.id;
    }
    final reach = switch (card['reach']) {
      'city' => ReminderReach.city,
      'area' => ReminderReach.area,
      _ => ReminderReach.place,
    };
    final ok = await places.save(
      PlaceReminder(
        id: 'did-$uid',
        note: note,
        place: '${card['place'] ?? ''}',
        lat: lat,
        lon: lng,
        radiusM: reach.radiusM,
        alarm: card['alarm'] == true,
        createdAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    return ok ? 'did-$uid' : _fail(uid, 'You have ${PlaceReminders.max} reminders. Remove one to add this.');
  }

  Future<String?> _time(String uid, Map<String, Object?> card) async {
    final now = DateTime.now();
    final minutes = card['minutes'];
    // "In 20 minutes" counts from the phone's own clock.
    final at = minutes is num
        ? now.add(Duration(seconds: (minutes * 60).round()))
        : DateTime.tryParse('${card['at'] ?? ''}')?.toLocal();
    if (at == null || !at.isAfter(now)) return _fail(uid, 'That time has passed.');
    final note = '${card['note'] ?? ''}'.trim();
    final times = TimeReminders.instance;
    await times.load();
    for (final r in times.state.value) {
      if (r.note.toLowerCase() == note.toLowerCase() && r.at.difference(at).inSeconds.abs() < 120) return r.id;
    }
    await times.save(TimeReminder(id: 'did-$uid', note: note, at: at));
    return 'did-$uid';
  }

  String? _fail(String uid, String why) {
    failed.value = {...failed.value, uid: why};
    return null;
  }

  Future<void> undo(Map<String, Object?> card) async {
    final id = ids.value[uidOf(card)];
    if (id == null) return;
    await (card['kind'] == 'place_reminder' ? PlaceReminders.instance.remove(id) : TimeReminders.instance.remove(id));
  }

  /// At sign-out, with the reminders themselves.
  Future<void> clear() async {
    ids.value = const {};
    failed.value = const {};
    await (await SharedPreferences.getInstance()).remove(prefsKey);
    await TimeReminders.instance.clear();
  }

  @visibleForTesting
  void forget() {
    _loaded = false;
    ids.value = const {};
    failed.value = const {};
  }
}
