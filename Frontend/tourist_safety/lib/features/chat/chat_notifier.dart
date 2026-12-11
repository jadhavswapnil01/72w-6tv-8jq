import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../../app/routes.dart';
import '../../app/shell/shell_tabs.dart';
import '../../core/notifications/app_notifications.dart';
import '../../core/push/push_channels.dart';
import 'chat_reply.dart';
import 'data/chat_models.dart';
import 'ui/chat_format.dart';
import 'ui/chat_sections.dart';

/// Which chat messages notify, and the recent lines of each conversation's notification.
class ChatNotificationBook {
  static const _max = 6;
  final _lines = <String, List<ChatMessage>>{};

  /// The lines to show for [m]'s conversation, or null when it should not notify.
  List<ChatMessage>? add(
    ChatMessage m, {
    required String meId,
    required String? onScreen,
  }) {
    if (m.senderId == meId ||
        m.kind == ChatKind.system ||
        m.conversationId == onScreen)
      return null;
    final list = _lines.putIfAbsent(m.conversationId, () => [])
      ..removeWhere((x) => x.id == m.id)
      ..add(m)
      // In the order they were written, as the chat shows them: over Bluetooth they can arrive out of order.
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    if (list.length > _max) list.removeRange(0, list.length - _max);
    return List.of(list);
  }

  /// [m] is already in its conversation's notification (it came as a push and live, say).
  bool has(ChatMessage m) => _lines[m.conversationId]?.any((x) => x.id == m.id) ?? false;

  /// The conversation was read: its next notification starts afresh.
  void read(String conversationId) => _lines.remove(conversationId);

  void clear() => _lines.clear();

  int get conversations => _lines.length;

  int get messages => _lines.values.fold(0, (sum, l) => sum + l.length);

  Iterable<MapEntry<String, List<ChatMessage>>> get entries => _lines.entries;
}

/// Shows chat notifications on the `saarthi_chat` channel, one per conversation (id 0 + the
/// conversation id as tag, exactly like the backend's pushes, so a push and a local notification
/// replace each other). With two or more conversations waiting, a group summary ties them
/// together ("5 new messages from 3 chats").
class ChatNotifier {
  ChatNotifier({AppNotifications? notifications})
    : _n = notifications ?? AppNotifications.instance {
    _n.dispatcher.onAction(openMessagesAction, () {
      ChatSections.show(ChatSection.messages);
      _n.dispatcher.dispatch(
        actionId: null,
        payload: Routes.tabs[ShellTabs.chat],
      );
    });
  }

  /// Dispatcher action: open the Chat tab on its Messages section.
  static const openMessagesAction = 'chat:open-messages';

  static const _groupKey = 'saarthi_chat_group';
  static const _summaryId = 1;
  static const _summaryTag = 'chat-summary';

  /// The generic "message from a phone nearby" notification the native side posts when no Dart
  /// code is running to decrypt (ChatInboxNotifier.kt). Keep these two in step with the Kotlin.
  static const _headlessId = 0x5C1;
  static const _headlessTag = 'nearby-chat';

  final AppNotifications _n;
  final book = ChatNotificationBook();
  final _titles = <String, String>{};

  Future<void> show(
    ChatMessage m, {
    required String meId,
    required String? onScreen,
    required String title,
    required bool group,
  }) async {
    if (book.has(m)) return; // shown already: no second sound
    final lines = book.add(m, meId: meId, onScreen: onScreen);
    if (lines == null) return;
    _titles[m.conversationId] = group ? title : (_who(m).name ?? title);
    await _n.ensureInitialized();
    unawaited(
      clearNearbyPlaceholder(),
    ); // a real, decrypted notification supersedes the generic one
    final style = MessagingStyleInformation(
      const Person(name: 'You'),
      conversationTitle: group ? title : null,
      groupConversation: group,
      messages: [
        for (final x in lines)
          Message(
            previewOf(x, meId: meId, group: false),
            DateTime.fromMillisecondsSinceEpoch(x.createdAt),
            _who(x),
          ),
      ],
    );
    final details = AndroidNotificationDetails(
      PushChannels.chat,
      'Messages',
      channelDescription: 'Group and direct messages',
      importance: Importance.high,
      priority: Priority.high,
      category: AndroidNotificationCategory.message,
      tag: m.conversationId,
      groupKey: _groupKey,
      styleInformation: style,
      actions: const [ChatReply.action],
    );
    try {
      await _n.plugin.show(
        id: 0,
        title: group ? title : _who(m).name,
        body: previewOf(m, meId: meId, group: group),
        notificationDetails: NotificationDetails(android: details),
        payload: '/chat/${Uri.encodeComponent(m.conversationId)}',
      );
      await _updateSummary(meId);
    } catch (e) {
      debugPrint('[chat] notification not shown: $e');
    }
  }

  static Person _who(ChatMessage x) => Person(
    name: x.kind == ChatKind.ai ? 'Saarthi' : (x.senderName ?? 'Someone'),
    key: x.senderId,
  );

  Future<void> _updateSummary(String meId) async {
    if (book.conversations < 2) {
      await _n.plugin.cancel(id: _summaryId, tag: _summaryTag);
      return;
    }
    final total = book.messages;
    final chats = book.conversations;
    final headline = '$total new messages';
    final details = AndroidNotificationDetails(
      PushChannels.chat,
      'Messages',
      channelDescription: 'Group and direct messages',
      importance: Importance.high,
      priority: Priority.high,
      category: AndroidNotificationCategory.message,
      tag: _summaryTag,
      groupKey: _groupKey,
      setAsGroupSummary: true,
      groupAlertBehavior: GroupAlertBehavior
          .children, // the children alert; the summary stays quiet
      onlyAlertOnce: true,
      styleInformation: InboxStyleInformation(
        [
          for (final e in book.entries)
            '${_titles[e.key] ?? 'Chat'}: ${previewOf(e.value.last, meId: meId, group: false)}',
        ],
        contentTitle: headline,
        summaryText: '$chats chats',
      ),
    );
    await _n.plugin.show(
      id: _summaryId,
      title: headline,
      body: '$chats chats',
      notificationDetails: NotificationDetails(android: details),
      payload: openMessagesAction,
    );
  }

  /// A reply typed into the notification could not be sent: the notification says so (replacing it also
  /// ends the system's "sending" spinner) and opens the chat when tapped.
  Future<void> replyNotSent(String conversationId) async {
    try {
      await _n.ensureInitialized();
      await _n.plugin.show(
        id: 0,
        title: 'Reply not sent',
        body: 'Open the chat to send it again.',
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            PushChannels.chat,
            'Messages',
            channelDescription: 'Group and direct messages',
            importance: Importance.high,
            priority: Priority.high,
            category: AndroidNotificationCategory.message,
            tag: conversationId,
            groupKey: _groupKey,
          ),
        ),
        payload: '/chat/${Uri.encodeComponent(conversationId)}',
      );
    } catch (e) {
      debugPrint('[chat] "reply not sent" not shown: $e');
    }
  }

  /// The conversation was opened: its notification goes.
  Future<void> read(String conversationId) async {
    book.read(conversationId);
    _titles.remove(conversationId);
    try {
      await _n.plugin.cancel(id: 0, tag: conversationId);
      if (book.conversations < 2)
        await _n.plugin.cancel(id: _summaryId, tag: _summaryTag);
    } catch (e) {
      debugPrint('[chat] notification not cleared: $e');
    }
  }

  /// Sign-out: nothing of this user's chats stays in the shade.
  Future<void> clear() async {
    final ids = _titles.keys.toList();
    book.clear();
    _titles.clear();
    try {
      for (final id in ids) {
        await _n.plugin.cancel(id: 0, tag: id);
      }
      await _n.plugin.cancel(id: _summaryId, tag: _summaryTag);
      await _n.plugin.cancel(id: _headlessId, tag: _headlessTag);
    } catch (e) {
      debugPrint('[chat] notifications not cleared: $e');
    }
  }

  /// Removes the generic notification the native side posted for messages that arrived over
  /// Bluetooth while the app was closed (they are read and shown properly once Dart runs).
  Future<void> clearNearbyPlaceholder() async {
    try {
      await _n.plugin.cancel(id: _headlessId, tag: _headlessTag);
    } catch (e) {
      debugPrint('[chat] placeholder not cleared: $e');
    }
  }
}
