import 'dart:async';
import 'dart:isolate';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;

import '../../core/net/connectivity_service.dart';
import '../../core/net/saarthi_http_client.dart';
import '../../services/database_service.dart';
import '../decisions/decisions.dart';
import '../safety/checkin.dart';
import '../dev/dev_flags.dart';
import '../me/me_question_notes.dart';
import 'chat_service.dart';

/// Replying from a chat notification.
///
/// flutter_local_notifications runs every action that does not open the app in a separate background isolate.
/// The reply goes to the app's own isolate when it is running (the chat it holds sends it, online or over
/// Bluetooth). When the app's screen is gone (swiped from recents, only the protection service alive), the
/// background isolate starts chat itself, sends the reply and lets go again.
class ChatReply {
  ChatReply._();

  static const actionId = 'chat:reply';
  static const _portName = 'saarthi.chat.reply';
  static ReceivePort? _port;

  /// The reply action every chat notification carries.
  static const action = AndroidNotificationAction(
    actionId,
    'Reply',
    inputs: [AndroidNotificationActionInput(label: 'Message')],
    allowGeneratedReplies: true,
    // The notification goes once the reply is on its way (or is replaced by a "not sent" note).
    cancelNotification: false,
    semanticAction: SemanticAction.reply,
  );

  /// The conversation of a chat notification, from its payload (`/chat/<id>`).
  static String? conversationOf(String? payload) {
    const prefix = '/chat/';
    if (payload == null || !payload.startsWith(prefix)) return null;
    return Uri.decodeComponent(payload.substring(prefix.length));
  }

  /// In the app's own isolate: replies typed into a notification while the app runs arrive here.
  static void listen() {
    if (_port != null) return;
    final port = _port = ReceivePort();
    IsolateNameServer.removePortNameMapping(_portName);
    IsolateNameServer.registerPortWithName(port.sendPort, _portName);
    port.listen((msg) {
      if (msg is! List || msg.length != 3) return;
      final [cid, text, ack] = msg;
      if (cid is! String || text is! String) return;
      if (ack is SendPort) ack.send(true); // still alive: the background isolate need not start chat
      unawaited(ChatService.instance.replyFromNotification(cid, text));
    });
  }

  /// Hands the reply to the app's isolate; false when it is not running (its port outlives it).
  static Future<bool> _handToApp(String cid, String text) async {
    final app = IsolateNameServer.lookupPortByName(_portName);
    if (app == null) return false;
    final ack = ReceivePort();
    try {
      app.send([cid, text, ack.sendPort]);
      return await ack.first.timeout(const Duration(seconds: 2), onTimeout: () => false) == true;
    } finally {
      ack.close();
    }
  }
}

/// The background handler for notification actions (registered in AppNotifications).
@pragma('vm:entry-point')
void notificationActionInBackground(NotificationResponse r) {
  // Yes / No / Undo on a notification about a change Saarthi suggests or made.
  if (r.actionId?.startsWith('decision:') ?? false) {
    unawaited(DecisionNotes.act(r));
    return;
  }
  // An answer to a question of Saarthi's.
  if (r.actionId?.startsWith(QuestionNotes.prefix) ?? false) {
    unawaited(QuestionNotes.act(r));
    return;
  }
  // I'm safe / 10 more minutes on the "Are you safe?" notification of a check-in.
  if (r.actionId?.startsWith('checkin:') ?? false) {
    unawaited(CheckInNotes.act(r));
    return;
  }
  if (r.actionId != ChatReply.actionId) return;
  final cid = ChatReply.conversationOf(r.payload);
  final text = r.input?.trim() ?? '';
  if (cid == null || text.isEmpty) return;
  unawaited(() async {
    if (await ChatReply._handToApp(cid, text)) return;
    await http.runWithClient(() => _replyWithAppClosed(cid, text), SaarthiHttpClient.new);
  }());
}

Future<void> _replyWithAppClosed(String cid, String text) async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  var sent = false;
  try {
    await DevFlagsService.instance.load(); // "Act offline" holds here too
    await ConnectivityService.instance.start(); // the route (internet or Bluetooth) needs the network truth
    final userId = (await DatabaseService().getUserProfile())?.id;
    if (userId != null) {
      await ChatService.instance.start(userId);
      sent = await ChatService.instance.replyFromNotification(cid, text);
    }
  } catch (e) {
    debugPrint('[chat] reply from a notification failed: $e');
  } finally {
    if (!sent) await ChatService.instance.notifier.replyNotSent(cid);
    await ChatService.instance.release();
    ConnectivityService.instance.stop();
  }
  debugPrint('[chat] reply from a notification (app closed): ${sent ? 'sent' : 'not sent'}');
}
