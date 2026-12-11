import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../ai/assistant/assistant_router.dart';
import '../../ai/assistant/local_llm.dart'
    show LocalAssistant, ThoughtTooLong, thoughtTooLongText;
import '../data/chat_models.dart';
import '../mentions.dart' show mentionMark;

const saarthiLaterNote = 'Saarthi will answer when you are back online.';

/// No model on this phone, so nothing can answer without the internet: say how to get one.
const saarthiNoModelNote =
    'Saarthi needs an offline model on this phone to answer without internet. Get one in Settings, '
    'Saarthi settings, Offline model and city guides. Until then Saarthi answers once you are back online.';

/// The phone's model reasoned until it ran out of room (a thinking model such as DeepSeek R1).
const saarthiThoughtTooLongNote = thoughtTooLongText;

/// `@saarthi` with no internet (design D4): the asker's phone answers with its own model and the
/// answer goes out like any message (origin local_ai, in reply to the mention). Without a model,
/// a note on this phone only; the backend answers once the question reaches it.
class LocalChatResponder {
  LocalChatResponder({
    required this.local,
    required this.meId,
    int Function()? now,
    String Function()? newId,
  }) : _now = now ?? (() => DateTime.now().millisecondsSinceEpoch),
       _newId = newId ?? (() => const Uuid().v7());

  final LocalBackend local;
  final String meId;
  final int Function() _now;
  final String Function() _newId;

  static const _context = 10;

  Future<ChatMessage> respond(
    ChatMessage trigger,
    List<ChatMessage> recent, {
    List<Uint8List> photos = const [],
  }) async {
    final at = _now() > trigger.createdAt ? _now() : trigger.createdAt + 1;
    var note = saarthiNoModelNote;
    final backend = local;
    try {
      if (await backend.available()) {
        note = saarthiLaterNote;
        // A photo question is about the photo: the group's earlier lines would only pull a small model away.
        if (photos.isNotEmpty && backend is LocalAssistant) backend.images = photos;
        final question = photos.isEmpty
            ? _question(trigger, recent)
            : _plain(trigger.body).replaceAll(RegExp(r'@saarthi\b', caseSensitive: false), '').trim();
        final answer =
            (await backend
                    .answer(question.isEmpty ? 'What is in this photo?' : question, personal: false)
                    .join())
                .trim();
        if (answer.isNotEmpty) {
          return ChatMessage(
            id: _newId(),
            conversationId: trigger.conversationId,
            senderId: meId,
            senderName: 'Saarthi',
            kind: ChatKind.ai,
            body: answer,
            replyTo: trigger.id,
            origin: ChatOrigin.localAi,
            createdAt: at,
            state: DeliveryState.sending,
          );
        }
      }
    } on ThoughtTooLong {
      note = saarthiThoughtTooLongNote;
    } catch (e) {
      debugPrint('[chat] offline @saarthi answer failed: $e');
    } finally {
      if (backend is LocalAssistant) backend.images = const [];
    }
    return ChatMessage(
      id: _newId(),
      conversationId: trigger.conversationId,
      senderId: meId,
      kind: ChatKind.system,
      body: note,
      replyTo: trigger.id,
      origin: ChatOrigin.localAi,
      createdAt: at,
      state: DeliveryState.received,
    );
  }

  /// The text without the invisible marks of chosen mentions.
  static String _plain(String? body) =>
      (body ?? '').replaceAll(mentionMark, '');

  String _question(ChatMessage trigger, List<ChatMessage> recent) {
    final lines = [
      for (final m
          in recent
              .where((m) => m.kind == ChatKind.text || m.kind == ChatKind.ai)
              .toList()
              .reversed
              .take(_context)
              .toList()
              .reversed)
        '${m.kind == ChatKind.ai
            ? 'Saarthi'
            : m.senderId == meId
            ? 'You'
            : (m.senderName ?? 'Someone')}: ${_plain(m.body)}',
    ];
    if (!recent.any((m) => m.id == trigger.id))
      lines.add('You: ${_plain(trigger.body)}');
    return 'A group chat between travellers (latest last):\n${lines.join('\n')}\n\n'
        'Answer the last message, which asks you (Saarthi), in under 80 words.';
  }
}
