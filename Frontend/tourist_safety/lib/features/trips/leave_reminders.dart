import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../app/routes.dart';
import '../../core/notifications/app_notifications.dart';
import '../../core/push/push_channels.dart';
import '../me/me_state.dart';
import '../me/me_store.dart';
import '../me/me_words.dart' show clockWords;
import 'now_faces.dart' show planClock;
import 'trip_api.dart';
import 'trip_plan.dart';

/// One notice before a journey of the trip: when to leave for it, or the evening before one that leaves early.
typedef LeaveNotice = ({int id, DateTime at, String title, String body});

/// "Time to leave" for the trains, buses and flights of the trip. The phone rings by itself, so it works without a network; every change
/// of the plan, and a better idea of how far the station is, sets it anew.
class LeaveReminders {
  LeaveReminders._();
  static final instance = LeaveReminders._();

  static const _set = 'leave_reminders', _off = 'leave_reminders_off', _ahead = Duration(days: 3);

  /// Fixed ids, away from those of the reminders people set themselves.
  static const _firstId = 0x20000000, _span = 0x0fffffff;

  final ValueNotifier<bool> on = ValueNotifier(true);
  bool _started = false;
  Future<void> _work = Future.value();

  Future<void> start() async {
    if (_started) return;
    _started = true;
    on.value = !((await SharedPreferences.getInstance()).getBool(_off) ?? false);
    TripApi.instance.changed.addListener(refresh);
    MeStore.instance.state.addListener(refresh);
    refresh();
  }

  Future<void> turn(bool yes) async {
    on.value = yes;
    await (await SharedPreferences.getInstance()).setBool(_off, !yes);
    refresh();
  }

  /// Signed out: nothing rings for the trip of somebody else.
  Future<void> stop() async {
    _started = false;
    TripApi.instance.changed.removeListener(refresh);
    MeStore.instance.state.removeListener(refresh);
    await _work;
    final prefs = await SharedPreferences.getInstance();
    for (final id in (jsonDecode(prefs.getString(_set) ?? '{}') as Map).keys) {
      await AppNotifications.instance.plugin.cancel(id: int.parse('$id'));
    }
    await prefs.remove(_set);
  }

  /// One after the other: two at once would each cancel what the other set.
  void refresh() => _work = _work.then((_) => _refresh()).catchError((Object e) => debugPrint('[leave] $e'));

  Future<void> _refresh() async {
    final plan = on.value ? (await TripApi.instance.kept())?.plan : null;
    final wanted = plan == null ? const <LeaveNotice>[] : leaveNotices(plan.items, DateTime.now(), me: MeStore.instance.state.value);
    final prefs = await SharedPreferences.getInstance();
    final old = {for (final e in (jsonDecode(prefs.getString(_set) ?? '{}') as Map).entries) int.parse('${e.key}'): '${e.value}'};
    final want = {for (final n in wanted) n.id: '${n.at.millisecondsSinceEpoch}|${n.title}|${n.body}'};
    if (mapEquals(old, want)) return;
    final plugin = AppNotifications.instance.plugin;
    await AppNotifications.instance.ensureInitialized();
    // What has rung stays in the drawer; only what is still to come is taken back.
    for (final MapEntry(:key, :value) in old.entries) {
      final at = DateTime.fromMillisecondsSinceEpoch(int.parse(value.split('|').first));
      if (!want.containsKey(key) && at.isAfter(DateTime.now())) await plugin.cancel(id: key);
    }
    final exact =
        await plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.canScheduleExactNotifications() ?? false;
    final channel = PushChannels.all.firstWhere((c) => c.id == PushChannels.general, orElse: () => PushChannels.all.last);
    for (final n in wanted) {
      if (old[n.id] == want[n.id]) continue;
      await plugin.zonedSchedule(
        id: n.id,
        title: n.title,
        body: n.body,
        scheduledDate: tz.TZDateTime.from(n.at, tz.UTC),
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            channel.id,
            channel.name,
            channelDescription: channel.description,
            importance: Importance.high,
            priority: Priority.high,
            category: AndroidNotificationCategory.reminder,
            styleInformation: BigTextStyleInformation(n.body),
          ),
        ),
        androidScheduleMode: exact ? AndroidScheduleMode.exactAllowWhileIdle : AndroidScheduleMode.inexactAllowWhileIdle,
        payload: Routes.trip,
      );
    }
    await prefs.setString(_set, jsonEncode({for (final e in want.entries) '${e.key}': e.value}));
  }

  static int idOf(String item, {bool evening = false}) =>
      _firstId | ('$item${evening ? '.eve' : ''}'.codeUnits.fold(17, (h, c) => (h * 31 + c) & _span));
}

/// How long before it leaves they should set out when nobody knows how far the station is.
int _usual(TravelMode? mode) => switch (mode) {
  TravelMode.flight => 180,
  TravelMode.train => 75,
  TravelMode.bus || TravelMode.ferry => 60,
  _ => 30,
};

/// What rings for the journeys of the next days: only those with an hour, and never for one they are at or on already.
List<LeaveNotice> leaveNotices(List<TripItem> items, DateTime now, {MeState? me}) {
  final out = <LeaveNotice>[];
  final there = const {MePhase.waiting, MePhase.journey}.contains(me?.phase) ? (me?.leg?.item ?? me?.next?.item) : null;
  for (final it in items) {
    if (it.kind != ItemKind.travel || it.mark != null || it.status == 'cancelled' || it.id == there || !hasClock(it.start)) continue;
    // A walk or an auto across the town needs no alarm.
    if (!const {TravelMode.train, TravelMode.bus, TravelMode.flight, TravelMode.ferry}.contains(it.mode)) continue;
    final starts = tripTime(it.start)!;
    if (!starts.isAfter(now) || starts.difference(now) > LeaveReminders._ahead) continue;
    final known = me?.next?.item == it.id ? planClock(me!.next!.leaveBy) : null;
    final leave = known ?? starts.subtract(Duration(minutes: _usual(it.mode)));
    final from = it.from?.name ?? it.from?.city;
    final what = [it.label, 'at ${clockWords(starts)}', if (from != null) 'from $from'].join(' ');
    final mode = it.mode!.label.toLowerCase(), seat = it.seat == null ? '' : '. Seat ${it.seat}';
    if (leave.isAfter(now)) {
      out.add((
        id: LeaveReminders.idOf(it.id),
        at: leave,
        title: known == null ? 'Your $mode leaves at ${clockWords(starts)}' : 'Time to leave for your $mode',
        body: '$what$seat',
      ));
    }
    // Before a night that ends early they hear of it while they can still set an alarm.
    if (leave.hour < 7) {
      final eve = DateTime(leave.year, leave.month, leave.day - 1, 20, 30);
      if (eve.isAfter(now)) {
        out.add((
          id: LeaveReminders.idOf(it.id, evening: true),
          at: eve,
          title: leave.hour < 4 ? 'You leave tonight' : 'Early start tomorrow',
          body: 'Leave by ${clockWords(leave)}: $what$seat',
        ));
      }
    }
  }
  return out..sort((a, b) => a.at.compareTo(b.at));
}
