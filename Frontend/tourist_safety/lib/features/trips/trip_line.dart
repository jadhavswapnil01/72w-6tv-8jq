import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:saarthi_core/saarthi_core.dart';

import '../../core/session/session_manager.dart';

import '../me/me_store.dart';
import 'trip_api.dart';
import 'trip_plan.dart';
import 'trip_sections.dart' show gotOff;
import 'trip_towns.dart' show arrivalOf;

/// One line of the always-on notification about the trip, shown from [from] until [until].
@immutable
class TripNote {
  const TripNote(this.kind, this.text, this.from, this.until, {this.route = 'trip'});

  /// next, now (a journey under way) or guide.
  final String kind;
  final String text;
  final DateTime from;
  final DateTime until;
  final String route;

  TripLine get wire => TripLine(
    kind: kind,
    text: text,
    route: route,
    fromMs: from.millisecondsSinceEpoch,
    untilMs: until.millisecondsSinceEpoch,
  );

  @override
  String toString() => '$kind "$text" ${from.toIso8601String()} - ${until.toIso8601String()}';
}

/// How long after its start a step stays "next" (people run a little late), and how far ahead the notification
/// looks.
const _grace = Duration(minutes: 20);
const _ahead = Duration(hours: 36);

/// The notification's lines for the coming day and a half, in time order: each step is "next" from the end of
/// the one before it until a little after its own start, and a timed journey is "under way" until it arrives.
/// Only timed steps count: a day with no times says nothing rather than guess. [behind]: rides they have got off already.
List<TripNote> tripNotes(TripPlan plan, DateTime now, {Set<String> behind = const {}}) {
  final timed = [
    for (final it in plan.items)
      if (hasClock(it.start) && tripTime(it.start) != null && it.mark == null && it.status != 'cancelled' && !behind.contains(it.id)) it,
  ]..sort((a, b) => tripTime(a.start)!.compareTo(tripTime(b.start)!));
  final out = <TripNote>[];
  var free = now.subtract(const Duration(minutes: 1));
  for (final it in timed) {
    final start = tripTime(it.start)!;
    final said = hasClock(it.end), end = it.kind == ItemKind.travel ? arrivalOf(it) : (said ? tripTime(it.end) : null);
    final travelling = it.kind == ItemKind.travel && end != null && end.isAfter(start);
    final over = (travelling ? end : start.add(_grace)).isBefore(now);
    if (over) {
      free = travelling ? end : start.add(_grace);
      continue;
    }
    if (start.isAfter(now.add(_ahead))) break;
    // A journey is "next" until it leaves, then "under way"; a place stays "next" a little past its time.
    final nextUntil = travelling ? start : start.add(_grace);
    if (nextUntil.isAfter(now) && nextUntil.isAfter(free)) {
      out.add(TripNote('next', 'Next: ${_what(it)} · ${_when(start, now)}', free, nextUntil));
    }
    if (travelling) {
      out.add(TripNote('now', '${_what(it)} · arrives ${said ? _clock(end) : 'about ${_hour(end)}'}', start.isAfter(free) ? start : free, end));
      free = end;
    } else {
      free = nextUntil;
    }
  }
  return out;
}

String _what(TripItem it) => switch (it.kind) {
  ItemKind.stay => 'Check in, ${it.place?.name ?? it.label}',
  ItemKind.visit => it.place?.name ?? it.label,
  ItemKind.travel => it.label,
};

/// "4 pm": nothing more exact is known where the ticket does not say when it arrives.
String _hour(DateTime t) => DateFormat('h a').format(t.add(const Duration(minutes: 30))).toLowerCase();

String _clock(DateTime t) => DateFormat('h:mm a').format(t).toLowerCase();

/// "2:30 pm" today, "Sat 6:15 am" on another day (stays right after midnight).
String _when(DateTime t, DateTime now) {
  final sameDay = t.year == now.year && t.month == now.month && t.day == now.day;
  return sameDay ? _clock(t) : '${DateFormat('EEE').format(t)} ${_clock(t)}';
}

/// Keeps the always-on notification's trip lines in step with the plan on the phone and with the tour the
/// traveller is on. The native service picks the line whose time has come, so it moves on with the app closed.
class TripLineSync {
  TripLineSync._();

  static final instance = TripLineSync._();

  TripNote? _guide;
  bool _listening = false;
  String _sent = '';

  /// Starts following trip changes and sends the lines once.
  void start() {
    if (!_listening) {
      _listening = true;
      TripApi.instance.changed.addListener(() => unawaited(refresh()));
      MeStore.instance.state.addListener(() => unawaited(refresh()));
      // Sign-out wipes the native copy; forget what was sent so the next user's lines go out.
      SessionManager.instance.onWipe('trip lines', () {
        _guide = null;
        _sent = '';
      });
    }
    unawaited(refresh());
  }

  /// The traveller opened the tour of [name]: the notification says so, with a button back to it, for 3 hours.
  void touring(int placeId, String name) {
    final now = DateTime.now();
    _guide = TripNote(
      'guide',
      'Guiding at $name',
      now.subtract(const Duration(minutes: 1)),
      now.add(const Duration(hours: 3)),
      route: 'tour/$placeId',
    );
    unawaited(refresh());
  }

  /// The tour is finished (all stops seen): back to the trip.
  void toured() {
    if (_guide == null) return;
    _guide = null;
    unawaited(refresh());
  }

  Future<void> refresh() async {
    try {
      final now = DateTime.now();
      final view = await TripApi.instance.kept();
      final guide = _guide?.until.isAfter(now) == true ? _guide : null;
      final me = MeStore.instance.state.value;
      final behind = {
        if (view != null && me != null)
          for (final i in view.plan.items)
            if (i.kind == ItemKind.travel && hasClock(i.start) && tripTime(i.start)!.isBefore(now) && gotOff(i, me)) i.id,
      };
      final notes = [?guide, ...?(view == null ? null : tripNotes(view.plan, now, behind: behind).take(12))];
      final key = notes.join('|');
      if (key == _sent) return;
      await SaarthiCore.setTripLines([for (final n in notes) n.wire]);
      _sent = key;
    } catch (e) {
      debugPrint('[trip-line] not sent: $e');
    }
  }
}
