// lib/features/me/me_question_notes.dart
//
// A question of Saarthi's as a notification: up to three answers as buttons. An answer does not open the app; it is sent from a
// background isolate. What needs the app (picking a place, a chat) opens it.
import 'dart:convert';
import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;

import '../../core/notifications/app_notifications.dart';
import '../../core/push/push_channels.dart';
import '../ai/assistant/chat_v2_api.dart';
import '../decisions/decisions.dart';
import 'me_question.dart';

class QuestionNotes {
  QuestionNotes._();

  static const prefix = 'question:', openStay = 'question-open:add_stay', openChat = 'question-open:chat', openRail = 'question-open:rail';

  static String _tag(String kind) => 'q-$kind';

  static Future<void> show(Map<String, dynamic> data) async {
    final kind = '${data['kind'] ?? ''}', item = '${data['item'] ?? ''}';
    if (kind.isEmpty) return;
    final answers = [
      for (final a in jsonDecode('${data['answers'] ?? '[]'}') as List) MeAnswer.of((a as Map).cast<String, Object?>()),
    ];
    await _show(
      kind,
      title: '${data['title'] ?? 'Saarthi'}',
      body: '${data['body'] ?? ''}',
      payload: Uri(path: '/home', queryParameters: {'question': kind, if (item.isNotEmpty) 'item': item}).toString(),
      actions: [
        for (final a in answers.take(3))
          a.open == null
              ? AndroidNotificationAction('$prefix${a.word}', a.label)
              : AndroidNotificationAction(switch (a.open) { 'chat' => openChat, 'rail' => openRail, _ => openStay }, a.label, showsUserInterface: true),
      ],
    );
  }

  static Future<void> _show(String kind, {required String title, required String body, String? payload, List<AndroidNotificationAction> actions = const [], Duration? timeout}) async {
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
            tag: _tag(kind),
            category: AndroidNotificationCategory.recommendation,
            onlyAlertOnce: true,
            timeoutAfter: (timeout ?? const Duration(hours: 6)).inMilliseconds,
            styleInformation: BigTextStyleInformation(body),
            actions: actions,
          ),
        ),
        payload: payload ?? '/home',
      );
    } catch (e) {
      debugPrint('[me] question not shown: $e');
    }
  }

  static Future<void> cancel(String kind) async {
    final n = AppNotifications.instance;
    try {
      await n.ensureInitialized();
      await n.plugin.cancel(id: 0, tag: _tag(kind));
    } catch (e) {
      debugPrint('[me] question not cancelled: $e');
    }
  }

  /// An answer tapped on the notification, in the background isolate (the app may be closed).
  static Future<void> act(NotificationResponse r) async {
    final asked = Uri.tryParse(r.payload ?? '')?.queryParameters ?? const {}, kind = asked['question'];
    if (kind == null) return;
    WidgetsFlutterBinding.ensureInitialized();
    DartPluginRegistrant.ensureInitialized();
    try {
      final j = await ChatV2Api(client: http.Client()).send(
        'POST',
        '/v2/me/question',
        body: {'kind': kind, 'item': ?asked['item'], 'answer': r.actionId!.substring(prefix.length), 'at': DateTime.now().toUtc().toIso8601String()},
      );
      final did = j is Map ? j['did'] as Map? : null;
      if (did != null) await _show(kind, title: '${did['text']}', body: 'You can change it in your trip.', timeout: const Duration(minutes: 30));
      Decisions.tellApp(plan: did != null);
    } on ChatV2Exception catch (e) {
      await _show(kind, title: e.message, body: 'Your trip shows how it is now.', timeout: const Duration(minutes: 30));
      Decisions.tellApp();
    } catch (e) {
      debugPrint('[me] answer from a notification failed: $e');
      await _show(kind, title: 'Your answer did not reach Saarthi', body: 'No connection. Answer on Home once you are online.', timeout: const Duration(hours: 2));
    }
  }
}
