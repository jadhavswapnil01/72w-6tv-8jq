// lib/features/reminders/place_reminders.dart
//
// "Remind me when I reach ...": a note tied to a place or a city. The native core keeps and watches them
// (Android geofencing, and the guardian's position while it runs), so they fire with Saarthi closed. Kept on the
// phone only; signing out removes them.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

/// How close counts as "there".
enum ReminderReach {
  /// A shop, a gate, a hotel: about 200 m.
  place(200, 'At the place'),

  /// Around a landmark or a neighbourhood: about 1 km.
  area(1000, 'Nearby, 1 km'),

  /// Entering the city: about 6 km.
  city(6000, 'Entering the city');

  const ReminderReach(this.radiusM, this.label);
  final double radiusM;
  final String label;

  static ReminderReach of(double r) => r >= 3000 ? city : (r >= 600 ? area : place);
}

@immutable
class PlaceReminder {
  const PlaceReminder({
    required this.id,
    required this.note,
    required this.place,
    required this.lat,
    required this.lon,
    required this.radiusM,
    this.alarm = false,
    this.repeat = false,
    this.createdAtMs = 0,
    this.lastFiredMs = 0,
  });

  factory PlaceReminder.create({
    required String note,
    required String place,
    required double lat,
    required double lon,
    required double radiusM,
    bool alarm = false,
    bool repeat = false,
  }) => PlaceReminder(
    id: const Uuid().v4(),
    note: note.trim(),
    place: place.trim(),
    lat: lat,
    lon: lon,
    radiusM: radiusM,
    alarm: alarm,
    repeat: repeat,
    createdAtMs: DateTime.now().millisecondsSinceEpoch,
  );

  factory PlaceReminder.fromJson(Map<String, dynamic> j) => PlaceReminder(
    id: '${j['id']}',
    note: '${j['note'] ?? ''}',
    place: '${j['place'] ?? ''}',
    lat: (j['lat'] as num).toDouble(),
    lon: (j['lon'] as num).toDouble(),
    radiusM: (j['radius_m'] as num?)?.toDouble() ?? 200,
    alarm: j['alarm'] == true,
    repeat: j['repeat'] == true,
    createdAtMs: (j['created_at_ms'] as num?)?.toInt() ?? 0,
    lastFiredMs: (j['last_fired_ms'] as num?)?.toInt() ?? 0,
  );

  final String id;
  final String note;
  final String place;
  final double lat;
  final double lon;
  final double radiusM;

  /// Rings like an alarm until "Done" (else a normal notification).
  final bool alarm;

  /// Every time they arrive (else once, then it is done).
  final bool repeat;
  final int createdAtMs;
  final int lastFiredMs;

  ReminderReach get reach => ReminderReach.of(radiusM);

  Map<String, dynamic> toJson() => {
    'id': id,
    'note': note,
    'place': place,
    'lat': lat,
    'lon': lon,
    'radius_m': radiusM,
    'alarm': alarm,
    'repeat': repeat,
    'created_at_ms': createdAtMs,
    'last_fired_ms': lastFiredMs,
  };
}

/// An alarm that rings right now, in the words of its notification.
typedef Ringing = ({String id, String title, String text});

@immutable
class RemindersState {
  const RemindersState({this.reminders = const [], this.permitted = true, this.watching = 0, this.problem, this.ringing = const []});

  final List<PlaceReminder> reminders;

  /// Location allowed all the time (Android watches places only then).
  final bool permitted;
  final int watching;
  final String? problem;
  final List<Ringing> ringing;
}

class PlaceReminders {
  PlaceReminders._() {
    // One fired, or its alarm was answered in the notification.
    _channel.setMethodCallHandler((call) async => call.method == 'changed' ? unawaited(load()) : null);
  }
  static final instance = PlaceReminders._();

  static const max = 20;
  static const _channel = MethodChannel('saarthi_core/reminders');

  final state = ValueNotifier<RemindersState>(const RemindersState());

  Future<void> load() async {
    try {
      final raw = await _channel.invokeMethod<String>('status');
      if (raw == null) return;
      final j = json.decode(raw) as Map<String, dynamic>;
      state.value = RemindersState(
        reminders: [
          for (final r in (j['reminders'] as List? ?? const []))
            PlaceReminder.fromJson(Map<String, dynamic>.from(r as Map)),
        ]..sort((a, b) => b.createdAtMs.compareTo(a.createdAtMs)),
        permitted: j['permitted'] == true,
        watching: (j['watching'] as num?)?.toInt() ?? 0,
        problem: j['problem'] as String?,
        ringing: [
          for (final r in (j['ringing'] as List? ?? const []))
            if (r is Map) (id: '${r['id']}', title: '${r['title']}', text: '${r['text']}'),
        ],
      );
    } on MissingPluginException {
      // Tests and platforms without the native core: nothing is watched.
    } catch (e) {
      debugPrint('[reminders] status: $e');
    }
  }

  /// Saves (or replaces) [r]. False when the list is full.
  Future<bool> save(PlaceReminder r) async {
    final ok = await _channel.invokeMethod<bool>('put', json.encode(r.toJson())) ?? false;
    await _settle();
    return ok;
  }

  Future<void> remove(String id) async {
    await _channel.invokeMethod<void>('remove', id);
    await _settle();
  }

  /// The traveller saw it: the ringing stops.
  Future<void> done(String id) async {
    await _channel.invokeMethod<void>('done', id);
    await load();
  }

  /// After the permission changed: watch them again.
  Future<void> rewatch() async {
    await _channel.invokeMethod<void>('rewatch');
    await _settle();
  }

  /// Registration with Android happens in the background: read the state again once it had a moment.
  Future<void> _settle() async {
    await load();
    await Future<void>.delayed(const Duration(milliseconds: 900));
    await load();
  }
}
