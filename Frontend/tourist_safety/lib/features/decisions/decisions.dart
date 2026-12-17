import 'dart:async';
import 'dart:isolate';
import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;

import '../../core/notifications/app_notifications.dart';
import '../../core/push/push_channels.dart';
import '../ai/assistant/chat_v2_api.dart';

/// Something Saarthi wants to change for the traveller ("Swap the museum for the cathedral?"), or one it
/// changed. Asked in a notification with two buttons; unanswered, Saarthi does [defaultAnswer] at
/// [deadline]. Saarthi only decides alone on reversible changes to the traveller's own plan, with Undo.
@immutable
class Decision {
  const Decision({
    required this.id,
    required this.kind,
    required this.title,
    required this.line,
    required this.icon,
    required this.yes,
    required this.no,
    required this.defaultAnswer,
    required this.deadline,
    required this.state,
    this.answer,
    this.by,
    this.result,
    this.decidedAt,
    this.canUndo = false,
  });

  factory Decision.fromJson(Map<String, Object?> j) {
    DateTime? at(Object? v) => v is num ? DateTime.fromMillisecondsSinceEpoch((v * 1000).round()) : null;
    return Decision(
      id: '${j['id'] ?? ''}',
      kind: '${j['kind'] ?? ''}',
      title: '${j['title'] ?? ''}',
      line: '${j['line'] ?? ''}',
      icon: '${j['icon'] ?? ''}',
      yes: '${j['yes'] ?? 'Yes'}',
      no: '${j['no'] ?? 'No'}',
      defaultAnswer: '${j['default'] ?? 'no'}',
      deadline: at(j['deadline']) ?? DateTime.now(),
      state: '${j['state'] ?? 'asked'}',
      answer: j['answer'] as String?,
      by: j['by'] as String?,
      result: j['result'] as String?,
      decidedAt: at(j['decided_at']),
      canUndo: j['can_undo'] == true,
    );
  }

  final String id;
  final String kind;
  final String title;
  final String line;
  final String icon;

  /// The words on the two buttons ("Swap", "Keep").
  final String yes;
  final String no;

  /// "yes" or "no": what happens at [deadline] without an answer.
  final String defaultAnswer;
  final DateTime deadline;

  /// asked, done, failed, kept or undone.
  final String state;
  final String? answer;

  /// Who decided: "user", or "auto" (nobody answered in time).
  final String? by;
  final String? result;
  final DateTime? decidedAt;
  final bool canUndo;

  bool get waiting => state == 'asked';
  bool get doesItAlone => defaultAnswer == 'yes';
}

/// The traveller's open questions and recent changes, kept for Home; answering and Undo.
class Decisions {
  Decisions._();
  static final Decisions instance = Decisions._();

  static const yesAction = 'decision:yes';
  static const noAction = 'decision:no';
  static const undoAction = 'decision:undo';
  static const _portName = 'saarthi.decisions';

  /// Waiting questions first, then the answered ones of the last day.
  final ValueNotifier<List<Decision>> items = ValueNotifier(const []);

  /// Bumped after a change to the plan (a swap made or undone), so plan views reload.
  final ValueNotifier<int> planChanged = ValueNotifier(0);

  ReceivePort? _port;
  Future<void>? _loading;

  /// In the app's isolate: an answer given from a notification (another isolate) refreshes Home.
  void listen() {
    if (_port != null) return;
    final port = _port = ReceivePort();
    IsolateNameServer.removePortNameMapping(_portName);
    IsolateNameServer.registerPortWithName(port.sendPort, _portName);
    port.listen((msg) {
      unawaited(refresh());
      if (msg == 'plan') planChanged.value++;
    });
  }

  /// Tells the app's isolate, if it runs, that something changed ([plan]: the trip too).
  static void tellApp({bool plan = false}) {
    try {
      IsolateNameServer.lookupPortByName(_portName)?.send(plan ? 'plan' : 'list');
    } catch (_) {
      // its isolate is gone; the name outlives it
    }
  }

  Future<void> refresh() => _loading ??= _fetch().whenComplete(() => _loading = null);

  Future<void> _fetch() async {
    try {
      final j = await ChatV2Api.instance.send('GET', '/v2/decisions');
      final list = j is Map ? j['decisions'] : null;
      items.value = [
        for (final d in (list is List ? list : const []).whereType<Map>()) Decision.fromJson(d.cast<String, Object?>()),
      ];
    } catch (e) {
      debugPrint('[decisions] not loaded: $e');
    }
  }

  /// Answers in the app. Throws [ChatV2Exception] ("That question is over") for a decided one.
  Future<Decision> answer(String id, {required bool yes}) async {
    try {
      final d = await _post('/v2/decisions/$id', {'answer': yes ? 'yes' : 'no'});
      if (d.state == 'done') planChanged.value++;
      unawaited(DecisionNotes.cancel(id));
      return d;
    } on ChatV2Exception {
      unawaited(refresh());
      rethrow;
    }
  }

  Future<Decision> undo(String id) async {
    try {
      final d = await _post('/v2/decisions/$id/undo', null);
      planChanged.value++;
      unawaited(DecisionNotes.cancel(id));
      return d;
    } on ChatV2Exception {
      unawaited(refresh());
      rethrow;
    }
  }

  Future<Decision> _post(String path, Map<String, Object?>? body) async {
    final j = await ChatV2Api.instance.send('POST', path, body: body);
    final d = Decision.fromJson((j as Map).cast<String, Object?>());
    items.value = [for (final o in items.value) o.id == d.id ? d : o];
    return d;
  }

  /// A decision push while the app is in front: Home redraws, and the notification with its
  /// buttons stays in the shade until answered.
  Future<void> onPush(Map<String, dynamic> data) async {
    unawaited(refresh());
    if (data['type'] == 'decision_done') planChanged.value++;
    await DecisionNotes.show(data);
  }
}

/// The notifications: the question with two buttons, and "Done" with Undo. Buttons do not open the
/// app: they run in a background isolate (see [decisionActionInBackground]).
class DecisionNotes {
  DecisionNotes._();

  static String _tag(String id) => 'd-$id';

  /// The decision a notification is about, from its payload (`/home?decision=<id>`).
  static String? idOf(String? payload) {
    if (payload == null) return null;
    return Uri.tryParse(payload)?.queryParameters['decision'];
  }

  static String _payload(String id) => '/home?decision=${Uri.encodeQueryComponent(id)}';

  /// Draws a `decision` (question) or `decision_done` (Saarthi did it) push.
  static Future<void> show(Map<String, dynamic> data) async {
    final id = '${data['id'] ?? ''}';
    if (id.isEmpty) return;
    final done = data['type'] == 'decision_done';
    await _show(
      id,
      title: '${data['title'] ?? 'Saarthi'}',
      body: '${data['body'] ?? ''}',
      actions: done
          ? const [AndroidNotificationAction(Decisions.undoAction, 'Undo')]
          : [
              // Yes keeps the notification up: it turns into "Done" with Undo once the change is made.
              AndroidNotificationAction(Decisions.yesAction, '${data['yes'] ?? 'Yes'}', cancelNotification: false),
              AndroidNotificationAction(Decisions.noAction, '${data['no'] ?? 'No'}'),
            ],
      timeout: done ? const Duration(hours: 12) : null,
    );
  }

  /// What a Yes from the notification did; replaces the question without a sound.
  static Future<void> _showResult(Decision d) => _show(
    d.id,
    title: d.state == 'done' ? 'Done' : 'Nothing changed',
    body: d.result ?? '',
    actions: d.canUndo ? const [AndroidNotificationAction(Decisions.undoAction, 'Undo')] : const [],
    timeout: Duration(hours: d.canUndo ? 6 : 1),
    quiet: true,
  );

  static Future<void> _show(
    String id, {
    required String title,
    required String body,
    required List<AndroidNotificationAction> actions,
    Duration? timeout,
    bool quiet = false,
  }) async {
    final n = AppNotifications.instance;
    try {
      await n.ensureInitialized();
      final channel = PushChannels.all.firstWhere((c) => c.id == PushChannels.trip);
      await n.plugin.show(
        id: 0,
        title: title,
        body: body,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            channel.id,
            channel.name,
            channelDescription: channel.description,
            tag: _tag(id),
            category: AndroidNotificationCategory.recommendation,
            onlyAlertOnce: quiet,
            timeoutAfter: timeout?.inMilliseconds,
            styleInformation: BigTextStyleInformation(body),
            actions: actions,
          ),
        ),
        payload: _payload(id),
      );
    } catch (e) {
      debugPrint('[decisions] notification not shown: $e');
    }
  }

  static Future<void> cancel(String id) async {
    final n = AppNotifications.instance;
    try {
      await n.ensureInitialized();
      await n.plugin.cancel(id: 0, tag: _tag(id));
    } catch (e) {
      debugPrint('[decisions] cancel failed: $e');
    }
  }

  /// A button pressed on a decision notification, in the background isolate (the app may be closed).
  static Future<void> act(NotificationResponse r) async {
    final id = idOf(r.payload);
    if (id == null) return;
    WidgetsFlutterBinding.ensureInitialized();
    DartPluginRegistrant.ensureInitialized();
    final api = ChatV2Api(client: http.Client());
    try {
      switch (r.actionId) {
        case Decisions.yesAction || Decisions.noAction:
          final yes = r.actionId == Decisions.yesAction;
          final j = await api.send('POST', '/v2/decisions/$id', body: {'answer': yes ? 'yes' : 'no'});
          final d = Decision.fromJson((j as Map).cast<String, Object?>());
          if (yes) await _showResult(d);
          Decisions.tellApp(plan: d.state == 'done');
        case Decisions.undoAction:
          await api.send('POST', '/v2/decisions/$id/undo');
          Decisions.tellApp(plan: true);
      }
    } on ChatV2Exception catch (e) {
      // Decided meanwhile (Saarthi's own time came, or an answer from the app).
      await _show(id, title: e.message, body: 'Home shows what Saarthi did.', actions: const [],
          timeout: const Duration(minutes: 30), quiet: true);
      Decisions.tellApp();
    } catch (e) {
      debugPrint('[decisions] answer from a notification failed: $e');
      await _show(
        id,
        title: 'Your answer did not reach Saarthi',
        body: 'No connection. Answer on Home once you are online.',
        actions: const [],
        timeout: const Duration(hours: 2),
        quiet: true,
      );
    }
  }
}
