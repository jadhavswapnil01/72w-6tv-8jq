import 'dart:async';
import 'dart:isolate';
import 'dart:ui' show DartPluginRegistrant, IsolateNameServer;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsFlutterBinding;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;
import 'package:saarthi_core/saarthi_core.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../app/routes.dart';
import '../../core/location/location_service.dart';
import '../../core/notifications/app_notifications.dart';
import '../../core/push/push_channels.dart';
import '../ai/assistant/chat_v2_api.dart';
import '../tracking/live_share_controller.dart';

/// A check-in timer that is running ("Walk me home", server `/v2/checkin`).
@immutable
class CheckIn {
  const CheckIn({
    required this.sessionId,
    required this.deadline,
    required this.grace,
    required this.note,
    required this.missed,
    required this.groups,
    this.started,
    this.toldAt,
  });

  static CheckIn? fromJson(Object? raw) {
    if (raw is! Map || raw['active'] != true) return null;
    return CheckIn(
      sessionId: '${raw['session_id']}',
      deadline: DateTime.fromMillisecondsSinceEpoch((raw['deadline'] as num).toInt()),
      grace: Duration(seconds: (raw['grace_s'] as num?)?.toInt() ?? 300),
      note: '${raw['note'] ?? ''}',
      missed: raw['state'] == 'escalated',
      groups: [
        for (final g in (raw['groups'] as List?) ?? const [])
          if (g is Map) (id: '${g['id']}', name: '${g['name'] ?? 'Group'}'),
      ],
      started: _time(raw['started']),
      toldAt: _time(raw['told_at']),
    );
  }

  static DateTime? _time(Object? ms) => ms is num ? DateTime.fromMillisecondsSinceEpoch(ms.toInt()) : null;

  final String sessionId;
  final DateTime deadline;
  final Duration grace;
  final String note;

  /// The deadline and the grace passed: the groups were told and can see where the traveller is.
  final bool missed;
  final List<({String id, String name})> groups;
  final DateTime? started;

  /// When the groups were told (a missed check-in).
  final DateTime? toldAt;

  /// How much of the time has gone, 0 to 1 (for the ring on Home).
  double progress(DateTime now) {
    final from = started;
    if (from == null) return 0;
    final total = deadline.difference(from).inSeconds;
    if (total <= 0) return 1;
    return (now.difference(from).inSeconds / total).clamp(0.0, 1.0);
  }

  /// When the groups are told if there is no answer.
  DateTime get tellAt => deadline.add(grace);

  String get groupWords => switch (groups.length) {
    0 => 'your group',
    1 => groups.first.name,
    2 => '${groups[0].name} and ${groups[1].name}',
    _ => '${groups[0].name} and ${groups.length - 1} more',
  };
}

/// Starts, extends and ends check-ins; keeps the phone's part (the private live share, the "Are you safe?"
/// notification at the deadline) in step with the server.
class CheckIns {
  CheckIns._();

  static final instance = CheckIns._();

  static const safeAction = 'checkin:safe';
  static const moreAction = 'checkin:more';
  static const _tag = 'checkin';
  static const _portName = 'saarthi.checkin';

  /// The running check-in, or null.
  final current = ValueNotifier<CheckIn?>(null);
  ReceivePort? _port;

  /// In the app's isolate: an answer given on the notification (another isolate) refreshes the app.
  void listen() {
    if (_port != null) return;
    final port = _port = ReceivePort();
    IsolateNameServer.removePortNameMapping(_portName);
    IsolateNameServer.registerPortWithName(port.sendPort, _portName);
    port.listen((_) => unawaited(refresh()));
  }

  static void tellApp() {
    try {
      IsolateNameServer.lookupPortByName(_portName)?.send('changed');
    } catch (_) {
      // its isolate is gone; the name outlives it
    }
  }

  Future<CheckIn?> refresh() async {
    try {
      final c = CheckIn.fromJson(await ChatV2Api.instance.send('GET', '/v2/checkin'));
      await _apply(c);
      return c;
    } catch (e) {
      debugPrint('[checkin] refresh failed: $e');
      return current.value;
    }
  }

  /// Starts a check-in: [minutes] from now, [groups] told if it is missed. Throws [ChatV2Exception] with a
  /// sentence to show when the server refuses.
  Future<CheckIn> start({required int minutes, required List<String> groups, String note = ''}) async {
    final interval = LocationService.instance.profileFor(LocationNeed.liveShare).interval.inSeconds;
    final c = CheckIn.fromJson(
      await ChatV2Api.instance.send(
        'POST',
        '/v2/checkin',
        body: {
          'minutes': minutes,
          'groups': groups,
          if (note.trim().isNotEmpty) 'note': note.trim(),
          'interval_s': interval.clamp(5, 60),
        },
      ),
    );
    if (c == null) throw const ChatV2Exception('The check-in did not start. Try again.');
    await _apply(c);
    return c;
  }

  Future<void> more([int minutes = 10]) async {
    final c = CheckIn.fromJson(await ChatV2Api.instance.send('POST', '/v2/checkin/more', body: {'minutes': minutes}));
    await _apply(c);
  }

  Future<void> safe() async {
    await ChatV2Api.instance.send('POST', '/v2/checkin/safe');
    await _apply(null);
  }

  /// The phone follows the server: positions go into the check-in's own session (nobody sees them until the
  /// deadline is missed), and the notification is set for the deadline.
  Future<void> _apply(CheckIn? c) async {
    final before = current.value;
    current.value = c;
    if (c == null) {
      await CheckInNotes.cancel();
      if (before != null) await _stopSharing(before.sessionId);
      return;
    }
    await CheckInNotes.scheduleFor(c);
    if (c.missed) await CheckInNotes.cancelScheduled();
    // A live share the traveller started themselves keeps running; the server reads its positions instead.
    if (LiveShareController.instance.value.active) return;
    try {
      final running = await SaarthiCore.liveShare();
      if (running?.sessionId == c.sessionId) return;
      await LocationService.instance.refreshPower();
      await SaarthiCore.startLiveShare(
        LiveShareSpec(
          sessionId: c.sessionId,
          label: c.missed ? c.groupWords : 'Check-in',
          endsAtMs: c.tellAt.add(const Duration(hours: 3)).millisecondsSinceEpoch,
          intervalMs: LocationService.instance.profileFor(LocationNeed.liveShare).interval.inMilliseconds,
        ),
      );
    } catch (e) {
      debugPrint('[checkin] positions not started: $e');
    }
  }

  Future<void> _stopSharing(String sessionId) async {
    try {
      if ((await SaarthiCore.liveShare())?.sessionId == sessionId) await SaarthiCore.stopLiveShare();
    } catch (e) {
      debugPrint('[checkin] positions not stopped: $e');
    }
  }

  /// A check-in push: "Are you safe?" at the deadline (drawn with its buttons), or "your group was told".
  Future<void> onPush(Map<String, dynamic> data) async {
    if (data['type'] == 'checkin_due') await CheckInNotes.showDue(data);
    unawaited(refresh());
  }
}

/// The "Are you safe?" notification: set on the phone for the deadline, and drawn again from the server's push
/// if the phone's own alarm was held back. I'm safe and 10 more minutes work with the app closed.
class CheckInNotes {
  CheckInNotes._();

  static const _scheduledId = 7301;

  static NotificationDetails _details(String body) {
    final channel = PushChannels.all.firstWhere((c) => c.id == PushChannels.alerts);
    return NotificationDetails(
      android: AndroidNotificationDetails(
        channel.id,
        channel.name,
        channelDescription: channel.description,
        tag: CheckIns._tag,
        importance: Importance.max,
        priority: Priority.max,
        category: AndroidNotificationCategory.alarm,
        ongoing: true,
        autoCancel: false,
        styleInformation: BigTextStyleInformation(body),
        actions: const [
          AndroidNotificationAction(CheckIns.safeAction, "I'm safe"),
          AndroidNotificationAction(CheckIns.moreAction, '10 more minutes'),
        ],
      ),
    );
  }

  static String _body(DateTime tellAt, String groups) {
    final h = tellAt.hour % 12 == 0 ? 12 : tellAt.hour % 12;
    final m = tellAt.minute.toString().padLeft(2, '0');
    return 'No answer by $h:$m ${tellAt.hour < 12 ? 'am' : 'pm'} and $groups sees where you are.';
  }

  static Future<void> scheduleFor(CheckIn c) async {
    final n = AppNotifications.instance;
    try {
      await n.ensureInitialized();
      await n.plugin.cancel(id: _scheduledId);
      if (!c.deadline.isAfter(DateTime.now())) return;
      final android = n.plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      final exact = await android?.canScheduleExactNotifications() ?? false;
      await n.plugin.zonedSchedule(
        id: _scheduledId,
        title: 'Are you safe?',
        body: _body(c.tellAt, c.groupWords),
        scheduledDate: tz.TZDateTime.from(c.deadline, tz.UTC),
        notificationDetails: _details(_body(c.tellAt, c.groupWords)),
        // Inexact may come a few minutes late; the server's push at the deadline is the backup.
        androidScheduleMode: exact
            ? AndroidScheduleMode.exactAllowWhileIdle
            : AndroidScheduleMode.inexactAllowWhileIdle,
        payload: Routes.checkIn,
      );
    } catch (e) {
      debugPrint('[checkin] notification not scheduled: $e');
    }
  }

  /// The server's "Are you safe?" push, drawn with the buttons (replaces the scheduled one if it showed).
  static Future<void> showDue(Map<String, dynamic> data) async {
    final n = AppNotifications.instance;
    try {
      await n.ensureInitialized();
      await n.plugin.cancel(id: _scheduledId);
      final deadline = int.tryParse('${data['deadline'] ?? ''}');
      final body = deadline == null
          ? '${data['body'] ?? 'Tap I\'m safe, or your group sees where you are.'}'
          : _body(DateTime.fromMillisecondsSinceEpoch(deadline).add(const Duration(minutes: 5)), 'your group');
      await n.plugin.show(
        id: 0,
        title: 'Are you safe?',
        body: body,
        notificationDetails: _details(body),
        payload: Routes.checkIn,
      );
    } catch (e) {
      debugPrint('[checkin] notification not shown: $e');
    }
  }

  static Future<void> cancelScheduled() async {
    try {
      await AppNotifications.instance.plugin.cancel(id: _scheduledId);
    } catch (_) {}
  }

  static Future<void> cancel() async {
    final n = AppNotifications.instance;
    try {
      await n.ensureInitialized();
      await n.plugin.cancel(id: _scheduledId);
      await n.plugin.cancel(id: 0, tag: CheckIns._tag);
    } catch (e) {
      debugPrint('[checkin] cancel failed: $e');
    }
  }

  static void _note(String title, String body) => unawaited(
    AppNotifications.instance.plugin.show(
      id: 0,
      title: title,
      body: body,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          PushChannels.alerts,
          'Safety alerts',
          tag: CheckIns._tag,
          onlyAlertOnce: true,
          timeoutAfter: const Duration(hours: 1).inMilliseconds,
        ),
      ),
      payload: Routes.checkIn,
    ),
  );

  /// A button on the notification, in the background isolate (the app may be closed).
  static Future<void> act(NotificationResponse r) async {
    WidgetsFlutterBinding.ensureInitialized();
    DartPluginRegistrant.ensureInitialized();
    final api = ChatV2Api(client: http.Client());
    await AppNotifications.instance.ensureInitialized();
    try {
      if (r.actionId == CheckIns.safeAction) {
        await api.send('POST', '/v2/checkin/safe');
        try {
          await SaarthiCore.stopLiveShare();
        } catch (_) {}
        _note('Glad you are safe', 'Your check-in has ended.');
        CheckIns.tellApp();
      } else if (r.actionId == CheckIns.moreAction) {
        await api.send('POST', '/v2/checkin/more', body: {'minutes': 10});
        _note('10 more minutes', 'Saarthi asks again in 10 minutes.');
        CheckIns.tellApp();
      }
    } catch (e) {
      debugPrint('[checkin] answer from the notification failed: $e');
      _note('Your answer did not reach Saarthi', 'No connection. Open Saarthi and tap I\'m safe.');
    }
  }
}
