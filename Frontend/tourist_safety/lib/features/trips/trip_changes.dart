// lib/features/trips/trip_changes.dart
//
// Changes to the trip from outside its own page (the map, a card): each goes onto the trip as the server has it now, is
// told in one line and can be taken back with one tap.
import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../widgets/app_feedback.dart';
import 'trip_api.dart';
import 'trip_editor.dart';
import 'trip_plan.dart';

/// A trip that was cleared: kept for a day, so it can come back after the Undo line is gone.
@immutable
class ClearedTrip {
  const ClearedTrip(this.plan, this.at);

  final TripPlan plan;
  final DateTime at;
}

class TripChanges {
  TripChanges._();

  static final instance = TripChanges._();
  static const _key = 'trip_cleared_v1';
  static const _undoFor = Duration(seconds: 8);

  final _api = TripApi.instance;

  /// How many changes are on their way.
  int _under = 0;

  /// Applies [change] to the trip as this phone has it; when the server has a newer one, to that. It shows at once and goes away again when it
  /// cannot be kept.
  Future<TripView> _put(TripPlan Function(TripPlan now) change) async {
    _under++;
    try {
      var now = (await _api.kept())?.plan;
      for (var left = 2; ; left--) {
        now ??= (await _api.get()).plan;
        // On top of a change that is still under way, for the eyes only.
        final before = _api.ahead.value, seen = before == null ? null : change(before), to = change(now);
        _api.ahead.value = seen ?? to;
        try {
          return await _api.save(to, rev: now.rev);
        } on TripConflict {
          if (left == 0) rethrow;
          now = null;
          if (_under == 1) _api.ahead.value = null;
        }
      }
    } finally {
      if (--_under == 0) _api.ahead.value = null;
    }
  }

  static TripPlan _with(TripPlan p, Iterable<TripItem> items) =>
      p.withItems([...p.items, for (final i in items) if (!p.items.any((x) => x.id == i.id)) i]);

  static TripPlan _without(TripPlan p, String id) => p.withItems([for (final i in p.items) if (i.id != id) i]);

  /// Runs [work]; what went wrong is told instead of thrown.
  Future<bool> _try(ScaffoldMessengerState? messenger, Future<void> Function() work) async {
    try {
      await work();
      return true;
    } catch (e) {
      debugPrint('[trip] change not saved: $e');
      if (messenger != null) {
        AppFeedback.showOn(messenger, 'Could not save. Check the internet and try again.', kind: FeedbackKind.error);
      }
      return false;
    }
  }

  void _tell(ScaffoldMessengerState? messenger, String text, Future<void> Function() undo) {
    if (messenger == null) return;
    AppFeedback.showOn(
      messenger,
      text,
      kind: FeedbackKind.success,
      duration: _undoFor,
      action: SnackBarAction(label: 'Undo', onPressed: () => unawaited(_try(messenger, undo))),
    );
  }

  /// Puts [item] on the trip. The item as it is now on the plan (with its id), or null when it could not be saved.
  Future<TripItem?> add(BuildContext context, TripItem item) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final it = item.id.isEmpty ? item.copyWith(id: 'p${const Uuid().v4().replaceAll('-', '').substring(0, 12)}') : item;
    final ok = await _try(messenger, () => _put((p) => _with(p, [it])));
    if (!ok) return null;
    final day = it.start == null ? null : whenText(it.start);
    _tell(messenger, day == null ? 'Added to your trip' : 'Added: $day', () => _put((p) => _without(p, it.id)));
    return it;
  }

  /// Gives the trip a new form in one step ([change] gets it as it is now) and tells it as [said]. Undo takes back exactly
  /// that; what was changed since stays.
  Future<bool> apply(BuildContext context, TripPlan Function(TripPlan now) change, {required String said}) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    var was = const <String, TripItem>{}, made = const <String, TripItem>{};
    final ok = await _try(messenger, () => _put((now) {
      final to = change(now);
      was = {for (final i in now.items) i.id: i};
      made = {for (final i in to.items) i.id: i};
      return to;
    }));
    if (!ok) return false;
    bool swapped(TripItem i) => made.containsKey(i.id) && !identical(made[i.id], was[i.id]);
    _tell(
      messenger,
      said,
      () => _put(
        (now) => _with(
          now.withItems([
            for (final i in now.items)
              if (!made.containsKey(i.id) || was.containsKey(i.id)) swapped(i) ? was[i.id]! : i,
          ]),
          [for (final i in was.values) if (!made.containsKey(i.id)) i],
        ),
      ),
    );
    return true;
  }

  /// Opens the editor for [item] and keeps what comes back.
  Future<bool> edit(BuildContext context, TripItem item, TripPlan plan) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final changed = await Navigator.of(context).push<TripItem>(
      MaterialPageRoute(builder: (_) => TripItemEditor(item: item, plan: plan), fullscreenDialog: true),
    );
    if (changed == null) return false;
    TripPlan swap(TripPlan p, TripItem to) => p.withItems([for (final i in p.items) i.id == to.id ? to : i]);
    final ok = await _try(messenger, () => _put((p) => swap(p, changed)));
    if (ok) _tell(messenger, 'Saved', () => _put((p) => swap(p, item)));
    return ok;
  }

  Future<bool> remove(BuildContext context, TripItem item) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final ok = await _try(messenger, () => _put((p) => _without(p, item.id)));
    if (ok) {
      _tell(
        messenger,
        item.locked ? 'Removed here. The booking itself is not cancelled.' : 'Removed: ${item.label}',
        () => _put((p) => _with(p, [item])),
      );
    }
    return ok;
  }

  /// Takes everything off the trip in one tap. It comes back with Undo, or from the empty trip within a day.
  Future<bool> clear(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    TripPlan? before;
    final ok = await _try(messenger, () async {
      await _put((p) {
        before = p;
        return TripPlan(rev: p.rev);
      });
    });
    final was = before;
    if (!ok || was == null || was.isEmpty) return ok;
    final cleared = ClearedTrip(was, DateTime.now());
    await _remember(cleared);
    _tell(messenger, 'Trip cleared', () => _back(cleared));
    return true;
  }

  Future<bool> bringBack(BuildContext context, ClearedTrip trip) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final ok = await _try(messenger, () => _back(trip));
    if (ok && messenger != null) AppFeedback.showOn(messenger, 'Your trip is back', kind: FeedbackKind.success);
    return ok;
  }

  Future<void> _back(ClearedTrip trip) async {
    await _put((p) {
      final all = _with(p, trip.plan.items);
      return TripPlan(rev: p.rev, title: p.title ?? trip.plan.title, items: all.items);
    });
    await _remember(null);
  }

  Future<void> _remember(ClearedTrip? trip) async {
    final prefs = await SharedPreferences.getInstance();
    if (trip == null) {
      await prefs.remove(_key);
    } else {
      await prefs.setString(_key, jsonEncode({'at': trip.at.toIso8601String(), 'plan': trip.plan.toJson()}));
    }
  }

  /// The trip cleared less than a day ago, if there is one.
  Future<ClearedTrip?> cleared() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key);
      if (raw == null) return null;
      final j = (jsonDecode(raw) as Map).cast<String, Object?>();
      final at = DateTime.parse('${j['at']}');
      if (DateTime.now().difference(at) > const Duration(days: 1)) {
        await _remember(null);
        return null;
      }
      return ClearedTrip(TripPlan.fromJson((j['plan'] as Map).cast<String, Object?>()), at);
    } catch (e) {
      debugPrint('[trip] cleared trip not read: $e');
      return null;
    }
  }
}
