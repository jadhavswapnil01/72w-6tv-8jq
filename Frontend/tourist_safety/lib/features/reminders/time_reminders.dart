// lib/features/reminders/time_reminders.dart
//
// "Remind me at 6 pm": a note tied to a time. A local notification (no network needed); the list is kept on the phone
// so the Reminders page can show, change and remove it. Signing out removes them.
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:uuid/uuid.dart';

import '../../app/routes.dart';
import '../../core/notifications/app_notifications.dart';
import '../../core/push/push_channels.dart';

@immutable
class TimeReminder {
  const TimeReminder({required this.id, required this.note, required this.at});

  factory TimeReminder.create(String note, DateTime at) =>
      TimeReminder(id: const Uuid().v4(), note: note.trim(), at: at);

  factory TimeReminder.fromJson(Map<String, Object?> j) => TimeReminder(
    id: '${j['id']}',
    note: '${j['note'] ?? ''}',
    at: DateTime.fromMillisecondsSinceEpoch((j['at_ms'] as num).toInt()),
  );

  final String id;
  final String note;
  final DateTime at;

  /// The Android notification of this reminder: the same after a restart, and away from the app's fixed ids.
  int get notificationId => 0x40000000 | id.codeUnits.fold(17, (h, c) => (h * 31 + c) & 0x3fffffff);

  Map<String, Object?> toJson() => {'id': id, 'note': note, 'at_ms': at.millisecondsSinceEpoch};
}

class TimeReminders {
  TimeReminders._();
  static final instance = TimeReminders._();

  static const _key = 'time_reminders';

  /// Still to come, the next one first.
  final state = ValueNotifier<List<TimeReminder>>(const []);

  /// False when Android only allows "about this time" (up to some minutes late).
  final exact = ValueNotifier<bool>(true);

  @visibleForTesting
  Future<void> Function(TimeReminder r) schedule = _schedule;
  @visibleForTesting
  Future<void> Function(int id) cancel = _cancel;

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      final now = DateTime.now();
      final all = [
        if (raw != null)
          for (final r in (jsonDecode(raw) as List).whereType<Map>()) TimeReminder.fromJson(r.cast<String, Object?>()),
      ];
      final waiting = [
        for (final r in all)
          if (r.at.isAfter(now)) r,
      ]..sort((a, b) => a.at.compareTo(b.at));
      state.value = waiting;
      if (waiting.length != all.length) await _keep(waiting);
      exact.value = await _android?.canScheduleExactNotifications() ?? true;
    } catch (e) {
      debugPrint('[reminders] times: $e');
    }
  }

  /// Sets (or replaces) [r].
  Future<void> save(TimeReminder r) async {
    await schedule(r);
    await _keep([
      for (final x in await _stored())
        if (x.id != r.id) x,
      r,
    ]);
    await load();
  }

  Future<void> remove(String id) async {
    final all = await _stored();
    for (final r in all.where((r) => r.id == id)) {
      await cancel(r.notificationId);
    }
    await _keep([
      for (final r in all)
        if (r.id != id) r,
    ]);
    await load();
  }

  Future<void> clear() async {
    for (final r in await _stored()) {
      await cancel(r.notificationId);
    }
    await (await SharedPreferences.getInstance()).remove(_key);
    state.value = const [];
  }

  /// Opens Android's "Alarms and reminders" switch, then sets the waiting ones again to the minute.
  Future<void> allowExact() async {
    await _android?.requestExactAlarmsPermission();
    await load();
    if (exact.value) {
      for (final r in state.value) {
        await schedule(r);
      }
    }
  }

  Future<List<TimeReminder>> _stored() async {
    final raw = (await SharedPreferences.getInstance()).getString(_key);
    if (raw == null) return const [];
    return [
      for (final r in (jsonDecode(raw) as List).whereType<Map>()) TimeReminder.fromJson(r.cast<String, Object?>()),
    ];
  }

  Future<void> _keep(List<TimeReminder> all) async =>
      (await SharedPreferences.getInstance()).setString(_key, jsonEncode([for (final r in all) r.toJson()]));

  static AndroidFlutterLocalNotificationsPlugin? get _android =>
      AppNotifications.instance.plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  static Future<void> _cancel(int id) => AppNotifications.instance.plugin.cancel(id: id);

  static Future<void> _schedule(TimeReminder r) async {
    await AppNotifications.instance.ensureInitialized();
    final channel = PushChannels.all.firstWhere(
      (c) => c.id == PushChannels.general,
      orElse: () => PushChannels.all.last,
    );
    final exact = await _android?.canScheduleExactNotifications() ?? false;
    await AppNotifications.instance.plugin.zonedSchedule(
      id: r.notificationId,
      title: 'Saarthi reminder',
      body: r.note,
      // The same instant in UTC: no time zone database needed.
      scheduledDate: tz.TZDateTime.from(r.at, tz.UTC),
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          channel.id,
          channel.name,
          channelDescription: channel.description,
          importance: Importance.high,
          priority: Priority.high,
          category: AndroidNotificationCategory.reminder,
          styleInformation: BigTextStyleInformation(r.note),
        ),
      ),
      // Without the switch for exact times Android may deliver it some minutes late.
      androidScheduleMode: exact ? AndroidScheduleMode.exactAllowWhileIdle : AndroidScheduleMode.inexactAllowWhileIdle,
      payload: Routes.reminders,
    );
  }
}

/// "5:30 pm" today, "tomorrow 7:00 am", or "Sat 21 Dec, 9:00 am".
String reminderWords(DateTime when, DateTime now) {
  final h = when.hour % 12 == 0 ? 12 : when.hour % 12;
  final clock = '$h:${when.minute.toString().padLeft(2, '0')} ${when.hour < 12 ? 'am' : 'pm'}';
  final gap = DateTime.utc(
    when.year,
    when.month,
    when.day,
  ).difference(DateTime.utc(now.year, now.month, now.day)).inDays;
  if (gap == 0) return clock;
  if (gap == 1) return 'tomorrow $clock';
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${days[when.weekday - 1]} ${when.day} ${months[when.month - 1]}, $clock';
}
