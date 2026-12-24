// lib/features/trips/trip_marks.dart
//
// Done, skipped, missed: one tap, at once on every screen, also without internet (sent when it is back), with Undo.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/net/connectivity_service.dart';
import '../../widgets/app_feedback.dart';
import '../ai/assistant/chat_v2_api.dart';
import '../me/me_store.dart';
import '../me/timeline.dart' show indiaClock;
import 'trip_api.dart';
import 'trip_plan.dart';

class TripMarks {
  TripMarks._() {
    ConnectivityService.instance.restored.listen((_) => unawaited(send()));
  }

  static final instance = TripMarks._();

  /// What was tapped and is not on the server yet, in order.
  static const _key = 'trip_marks_v1';

  Future<void>? _sending;

  Future<List<Map<String, Object?>>> _waiting() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key);
      return raw == null ? [] : [for (final m in jsonDecode(raw) as List) (m as Map).cast<String, Object?>()];
    } catch (e) {
      debugPrint('[trip] marks not read: $e');
      return [];
    }
  }

  Future<void> _keep(List<Map<String, Object?>> all) async {
    final prefs = await SharedPreferences.getInstance();
    all.isEmpty ? await prefs.remove(_key) : await prefs.setString(_key, jsonEncode(all));
  }

  /// [item] is [mark] now, or open again without one. Tells it in one line that can be taken back.
  Future<void> set(BuildContext context, TripItem item, TripMark? mark) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    unawaited(HapticFeedback.lightImpact());
    final now = indiaClock(DateTime.now());
    String? start, end;
    if (mark == TripMark.done) {
      final seen = MeStore.instance.state.value?.today.where((d) => d.item == item.id).firstOrNull;
      start = seen?.start == null ? null : wireTime(seen!.start!);
      // Ticked on its own day it is over now; for an older one nobody knows when it was.
      final today = tripDay(item.start) == null || tripDay(item.start) == DateTime(now.year, now.month, now.day);
      end = seen?.end != null ? wireTime(seen!.end!) : (today ? wireTime(now) : null);
    }
    await _put(item.id, mark, start: start, end: end, by: 'you');
    if (messenger == null) return;
    AppFeedback.showOn(
      messenger,
      switch (mark) {
        TripMark.done => 'Done: ${item.label}',
        TripMark.skipped => 'Skipped: ${item.label}',
        TripMark.missed => 'Missed: ${item.label}',
        null => 'Open again: ${item.label}',
      },
      kind: mark == null ? FeedbackKind.info : FeedbackKind.success,
      duration: const Duration(seconds: 8),
      haptic: false,
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () => unawaited(_put(item.id, item.mark, start: item.actualStart, end: item.actualEnd, by: item.by)),
      ),
    );
  }

  Future<void> _put(String item, TripMark? mark, {String? start, String? end, String? by}) async {
    final one = <String, Object?>{
      'item': item,
      'state': mark?.name ?? 'open',
      'start': start,
      'end': end,
      'by': by,
      'at': DateTime.now().toUtc().toIso8601String(),
    };
    await _keep([
      for (final m in await _waiting())
        if (m['item'] != item) m, // only the last word about a thing counts
      one,
    ]);
    await TripApi.instance.redraw();
    final me = MeStore.instance;
    if (me.on && !ConnectivityService.instance.current.serverUsable && mark != TripMark.missed) {
      unawaited(me.said(mark?.name ?? 'later', item: item)); // the phone's own view of the day follows too
    }
    await send();
  }

  /// Sends what waits. What the server refuses for good (the item is gone) is let go.
  Future<void> send() => _sending ??= _send().whenComplete(() => _sending = null);

  Future<void> _send() async {
    Object? trip;
    while (ConnectivityService.instance.current.serverUsable) {
      final m = (await _waiting()).firstOrNull;
      if (m == null) break;
      try {
        trip = await ChatV2Api.instance.send('POST', '/v2/trip/items/${Uri.encodeComponent('${m['item']}')}/state', body: {...m}..remove('item'));
      } on ChatV2Exception catch (e) {
        final code = e.status ?? 0;
        if (code < 400 || code >= 500 || const {401, 408, 429}.contains(code)) break;
        debugPrint('[trip] mark refused: $code');
      } catch (e) {
        debugPrint('[trip] mark not sent: $e');
        break;
      }
      await _keep([
        for (final w in await _waiting())
          if (w['item'] != m['item'] || w['at'] != m['at']) w, // tapped again meanwhile: that one still goes
      ]);
    }
    if (trip != null) await TripApi.instance.marked(trip);
  }

  /// The trip as the server sent it, with the marks it does not have yet.
  Future<Object?> onto(Object? trip) async {
    final all = await _waiting();
    if (all.isEmpty || trip is! Map || trip['plan'] is! Map) return trip;
    final plan = trip['plan'] as Map;
    final by = {for (final m in all) m['item']: m};
    return {
      ...trip,
      'plan': {
        ...plan,
        'items': [
          for (final i in plan['items'] as List? ?? const [])
            if (i is Map && by[i['id']] != null)
              {
                ...i,
                'state': by[i['id']]!['state'] == 'open' ? null : by[i['id']]!['state'],
                'actual_start': by[i['id']]!['start'],
                'actual_end': by[i['id']]!['end'],
                'by': by[i['id']]!['by'],
              }
            else
              i,
        ],
      },
    };
  }
}
