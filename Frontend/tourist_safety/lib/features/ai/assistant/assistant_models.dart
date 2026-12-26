import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'assistant_router.dart';
import 'assistant_tools.dart';
import 'chat_v2.dart';

/// What a stopped answer shows when nothing had been written yet.
const stoppedText = 'Stopped.';

enum AssistantRole { user, assistant }

/// One message of an assistant conversation. A [ChangeNotifier] so that while an answer streams in
/// only its own bubble rebuilds, not the whole list.
class AssistantMessage extends ChangeNotifier {
  AssistantMessage({
    required this.id,
    required this.conversationId,
    required this.role,
    String text = '',
    this.source = AnswerSource.online,
    this.streaming = false,
    this.failed = false,
    this.shared = const [],
    this.steps = const [],
    this.images = const [],
    this.cards = const [],
    this.actions = const [],
    this.depth,
    this.flow,
    int? createdAt,
  }) : _text = text,
       createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch;

  final String id;
  final String conversationId;
  final AssistantRole role;
  final int createdAt;

  String _text;
  AnswerSource source;
  bool streaming;
  bool failed;

  /// What went to the server with the question (e.g. "city", "health conditions"); empty for
  /// answers written on the phone.
  List<String> shared;

  /// What the assistant did while writing this answer (looked up the guide, opened directions).
  List<ToolStep> steps;

  /// Photos sent with this question (kept for this session; they are not saved with the chat).
  final List<Uint8List> images;

  /// Cards drawn under an online answer (place, map, day plan, weather...), as the server sent
  /// them; the traveller can edit some (a checklist, a day plan).
  List<Map<String, Object?>> cards;

  /// Buttons offered with the answer (call, directions, add to trip...).
  List<ChatAction> actions;

  /// How many of them came before the first word: the buttons for an emergency. They stand above it, also
  /// when the chat is opened again.
  late int urgent = actions.takeWhile((a) => urgentButtons.any(a.same)).length;

  /// When all the words were there and the cards came, if that was just now: they build themselves under them.
  DateTime? builtAt;

  /// How long the server made this answer, while it can still be asked for shorter or fuller; null once it was.
  String? depth;

  /// How the server got to this answer (its number there): goes along with a thumb.
  String? flow;

  bool get fromUser => role == AssistantRole.user;
  String get text => _text;

  void append(String more) {
    if (more.isEmpty) return;
    _text += more;
    notifyListeners();
  }

  void update({
    String? text,
    AnswerSource? source,
    bool? streaming,
    bool? failed,
    List<String>? shared,
    List<ToolStep>? steps,
    List<Map<String, Object?>>? cards,
    List<ChatAction>? actions,
  }) {
    if (text != null) _text = text;
    if (cards != null) this.cards = cards;
    if (actions != null) this.actions = actions;
    if (source != null) this.source = source;
    if (streaming != null) this.streaming = streaming;
    if (failed != null) this.failed = failed;
    if (shared != null) this.shared = shared;
    if (steps != null) this.steps = steps;
    notifyListeners();
  }
}

@immutable
class AssistantConversation {
  const AssistantConversation({
    required this.id,
    required this.title,
    required this.updatedAt,
    this.messageCount = 0,
  });

  final String id;
  final String title;
  final int updatedAt;
  final int messageCount;
}

/// The turns to hand a backend: finished, non-empty messages before [upTo] (exclusive), newest
/// [maxTurns] of them, oldest first. Failed or unfinished answers are not history, and neither is a question that
/// got none: sent along, it was answered together with (or instead of) the next one.
List<HistoryTurn> historyFor(
  List<AssistantMessage> messages, {
  int? upTo,
  int maxTurns = 12,
}) {
  final end = upTo ?? messages.length;
  final turns = <HistoryTurn>[];
  for (var i = 0; i < end && i < messages.length; i++) {
    final m = messages[i];
    if (m.streaming ||
        m.failed ||
        m.text.trim().isEmpty ||
        m.text == stoppedText)
      continue;
    if (!m.fromUser && m.source == AnswerSource.none)
      continue; // "no model" notes are not answers
    if (m.fromUser && turns.isNotEmpty && turns.last.user) turns.removeLast();
    turns.add(HistoryTurn(user: m.fromUser, text: m.text.trim(), onPhone: !m.fromUser && m.source == AnswerSource.local));
  }
  if (turns.isNotEmpty && turns.last.user) turns.removeLast();
  return turns.length <= maxTurns
      ? turns
      : turns.sublist(turns.length - maxTurns);
}
