import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../app/routes.dart';
import '../../../app/shell/shell_tabs.dart';
import '../../../core/net/connectivity_service.dart';
import '../../../core/notifications/app_event.dart';
import '../../../core/notifications/app_events.dart';
import '../../../core/notifications/app_notifications.dart';
import '../../../core/push/push_channels.dart';
import '../../chat/ui/chat_sections.dart';
import 'assistant_router.dart';
import 'local_llm.dart';
import 'online_assistant.dart';

/// One line of the Saarthi conversation (moved out of assistant_screen.dart).
class AssistantMessage {
  AssistantMessage.user(this.text)
    : fromUser = true,
      source = AnswerSource.online,
      streaming = false,
      failed = false;

  AssistantMessage.answer()
    : fromUser = false,
      text = '',
      source = AnswerSource.online,
      streaming = true,
      failed = false;

  AssistantMessage._restored({
    required this.fromUser,
    required this.text,
    required this.source,
    required this.failed,
  }) : streaming = false;

  factory AssistantMessage.fromJson(Map<String, Object?> j) {
    final name = j['source'] as String?;
    return AssistantMessage._restored(
      fromUser: j['user'] == true,
      text: (j['text'] as String?) ?? '',
      source: AnswerSource.values.firstWhere(
        (s) => s.name == name,
        orElse: () => AnswerSource.online,
      ),
      failed: j['failed'] == true,
    );
  }

  final bool fromUser;
  String text;
  AnswerSource source;
  bool streaming;
  bool failed;

  Map<String, Object?> toJson() => {
    'user': fromUser,
    'text': text,
    'source': source.name,
    'failed': failed,
  };
}

/// Owns the Saarthi conversation so it no longer lives and dies with the screen:
///  * the answer keeps streaming while the user is on another tab or the app is in the background;
///  * the conversation is saved (per user) and restored after a restart;
///  * an answer that finishes (or fails) while the user is not looking raises an unread dot on the
///    Saarthi segment and goes through the app's event pipeline (banner / system notification).
///
/// Android can still freeze the network of a backgrounded app that has no foreground service;
/// then the answer fails and the user is told so, instead of finding nothing later.
class AssistantSession extends ChangeNotifier {
  AssistantSession._();
  static final AssistantSession instance = AssistantSession._();

  /// Dispatcher action: open the Chat tab on the Saarthi section.
  static const actionOpen = 'assistant:open';

  static const _maxStored = 40;
  static const _eventId = 'assistant-answer';

  final List<AssistantMessage> messages = [];
  final LocalAssistant _local = LocalAssistant();
  late final AssistantRouter _router = AssistantRouter(
    online: OnlineAssistant(),
    local: _local,
    isOnline: () => !ConnectivityService.instance.current.offline,
  );

  StreamSubscription<AssistantChunk>? _answer;
  String? _userId;

  /// Set by the visible assistant screen: true while the user is looking at the Saarthi section
  /// (Chat tab, Saarthi section, app in front).
  bool Function()? watching;

  bool get busy => _answer != null;

  bool get unread => ChatSections.assistantUnread.value;

  /// Registers the tap action used by banners and notifications (idempotent).
  void attach() {
    final dispatcher = AppNotifications.instance.dispatcher;
    dispatcher.onAction(actionOpen, () {
      ChatSections.show(ChatSection.saarthi);
      dispatcher.dispatch(actionId: null, payload: Routes.tabs[ShellTabs.chat]);
    });
  }

  static String _key(String userId) => 'assistant.history.v1.$userId';

  /// Loads this user's saved conversation (once per sign-in).
  Future<void> restore(String userId) async {
    if (_userId == userId) return;
    _userId = userId;
    if (messages.isNotEmpty) return;
    try {
      final raw = (await SharedPreferences.getInstance()).getString(
        _key(userId),
      );
      if (raw == null) return;
      final list = (jsonDecode(raw) as List).cast<Map<String, Object?>>();
      messages.addAll(list.map(AssistantMessage.fromJson));
      notifyListeners();
    } catch (e) {
      debugPrint('[assistant] history not restored: $e');
    }
  }

  void send(String text) {
    final question = text.trim();
    if (question.isEmpty || busy) return;
    final answer = AssistantMessage.answer();
    messages
      ..add(AssistantMessage.user(question))
      ..add(answer);
    notifyListeners();
    unawaited(_persist());
    _answer = _router
        .ask(question)
        .listen(
          (chunk) {
            answer.source = chunk.source;
            answer.text += chunk.text;
            notifyListeners();
          },
          onError: (Object e) {
            debugPrint('[assistant] answer failed: $e');
            answer.failed = true;
            if (answer.text.isEmpty) answer.text = answerFailureText(e);
            // cancelOnError cancels the subscription, so onDone never fires after an error.
            _complete(answer);
          },
          onDone: () => _complete(answer),
          cancelOnError: true,
        );
  }

  void _complete(AssistantMessage answer) {
    answer.streaming = false;
    _answer = null;
    notifyListeners();
    unawaited(_persist());
    _announce(answer);
  }

  Future<void> stop() async {
    final last = messages.lastOrNull;
    final running = _answer;
    _answer = null;
    if (last != null && !last.fromUser) {
      last.streaming = false;
      if (last.text.trim().isEmpty) last.text = 'Stopped.';
    }
    notifyListeners();
    unawaited(_persist());
    // The screen updates at once; the model can take a moment to stop.
    await running?.cancel();
    await _local.stop();
  }

  void newChat() {
    unawaited(stop());
    messages.clear();
    notifyListeners();
    unawaited(_persist());
    markSeen();
  }

  /// The user is looking at the assistant: clear the unread dot and the notification.
  void markSeen() {
    if (unread) ChatSections.assistantUnread.value = false;
    unawaited(AppEvents.instance.withdraw(_eventId));
  }

  /// Sign-out: stop, forget the conversation and delete it from the phone.
  Future<void> forget() async {
    final userId = _userId;
    _userId = null;
    await _answer?.cancel();
    _answer = null;
    messages.clear();
    ChatSections.assistantUnread.value = false;
    notifyListeners();
    unawaited(AppEvents.instance.withdraw(_eventId));
    if (userId != null) {
      try {
        await (await SharedPreferences.getInstance()).remove(_key(userId));
      } catch (e) {
        debugPrint('[assistant] history not deleted: $e');
      }
    }
  }

  void _announce(AssistantMessage answer) {
    if (answer.text.trim().isEmpty) return;
    if (watching?.call() ?? false) return; // the user sees it arrive
    ChatSections.assistantUnread.value = true;
    unawaited(
      AppEvents.instance.emit(
        AppEvent(
          id: _eventId,
          kind: AppEventKind.assistant,
          severity: answer.failed
              ? AppEventSeverity.warning
              : AppEventSeverity.success,
          title: answer.failed
              ? 'Saarthi could not finish answering'
              : 'Saarthi answered',
          body: answer.failed
              ? 'Open the chat to see where it stopped, then ask again.'
              : _preview(answer.text),
          channelId: PushChannels.assistant,
          route: actionOpen,
        ),
      ),
    );
  }

  static String _preview(String markdown) {
    final plain = markdown
        .replaceAll(RegExp(r'[*_`#>\[\]]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return plain.length <= 140
        ? plain
        : '${plain.substring(0, 139).trimRight()}...';
  }

  Future<void> _persist() async {
    final userId = _userId;
    if (userId == null) return;
    try {
      final recent = messages.length > _maxStored
          ? messages.sublist(messages.length - _maxStored)
          : messages;
      final data = [
        for (final m in recent)
          if (!m.streaming) m.toJson(),
      ];
      await (await SharedPreferences.getInstance()).setString(
        _key(userId),
        jsonEncode(data),
      );
    } catch (e) {
      debugPrint('[assistant] history not saved: $e');
    }
  }
}
