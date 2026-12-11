import 'dart:async';
import 'dart:isolate';
import 'dart:ui';

import 'package:flutter/foundation.dart';

import 'chat_notifier.dart';
import 'data/chat_models.dart';

/// Chat pushes from the backend are data only: the app draws them exactly like its own chat notifications
/// (the conversation's recent lines, the sender's name, a Reply box). A push drawn by the system had none of that.
class ChatPush {
  ChatPush._();

  static const _portName = 'saarthi.chat.push';
  static ReceivePort? _port;
  static ChatNotifier? _here;

  /// The message a chat push describes; null when it is not one.
  static ChatMessage? messageOf(Map<String, dynamic> data) {
    if (data['type'] != 'chat') return null;
    final cid = data['conversation_id'] as String?;
    final id = data['message_id'] as String?;
    if (cid == null || cid.isEmpty || id == null || id.isEmpty) return null;
    final kind = data['kind'] as String?;
    final text = (data['text'] as String?) ?? _bodyText(data);
    return ChatMessage(
      id: id,
      conversationId: cid,
      senderId: (data['sender_id'] as String?) ?? '',
      senderName: data['sender_name'] as String?,
      // A voice note is announced, not played, from a notification.
      kind: kind == 'ai' ? ChatKind.ai : ChatKind.text,
      body: kind == 'voice' ? 'Voice message' : text,
      origin: ChatOrigin.online,
      createdAt: int.tryParse('${data['created_at'] ?? ''}') ?? DateTime.now().millisecondsSinceEpoch,
      state: DeliveryState.delivered,
    );
  }

  /// The notification's title and whether it is a group's.
  static ({String title, bool group}) headOf(Map<String, dynamic> data) {
    final group = data['direct'] != '1' && !('${data['conversation_id']}').startsWith('dm-');
    final title = (data['conversation_title'] as String?)?.trim();
    return (
      title: (title == null || title.isEmpty) ? ((data['title'] as String?) ?? 'Saarthi') : title,
      group: group,
    );
  }

  /// Older backends sent "Sender: text" as the body of a group push.
  static String? _bodyText(Map<String, dynamic> data) {
    final body = data['body'] as String?;
    final sender = data['sender_name'] as String?;
    if (body != null && sender != null && body.startsWith('$sender: ')) return body.substring(sender.length + 2);
    return body;
  }

  /// In an isolate that runs chat (the app, or headless chat): pushes received in the background come here, so the
  /// notification keeps the conversation's earlier lines and a message already shown is not shown twice.
  static void listen(Future<void> Function(Map<String, dynamic> data) show) {
    if (_port != null) return;
    final port = _port = ReceivePort();
    IsolateNameServer.removePortNameMapping(_portName);
    IsolateNameServer.registerPortWithName(port.sendPort, _portName);
    port.listen((msg) {
      if (msg is! List || msg.length != 2) return;
      final [data, ack] = msg;
      if (data is! Map) return;
      if (ack is SendPort) ack.send(true);
      unawaited(show(Map<String, dynamic>.from(data)));
    });
  }

  /// In the push's background isolate: hand the push to chat if it runs, else draw it here.
  static Future<void> showInBackground(Map<String, dynamic> data) async {
    final m = messageOf(data);
    if (m == null) return;
    if (await _handToChat(data)) return;
    final head = headOf(data);
    try {
      await (_here ??= ChatNotifier()).show(m, meId: '', onScreen: null, title: head.title, group: head.group);
    } catch (e) {
      debugPrint('[chat] push not shown: $e');
    }
  }

  static Future<bool> _handToChat(Map<String, dynamic> data) async {
    final chat = IsolateNameServer.lookupPortByName(_portName);
    if (chat == null) return false;
    final ack = ReceivePort();
    try {
      chat.send([data, ack.sendPort]);
      return await ack.first.timeout(const Duration(seconds: 2), onTimeout: () => false) == true;
    } catch (_) {
      return false; // its isolate is gone; the name outlives it
    } finally {
      ack.close();
    }
  }
}
