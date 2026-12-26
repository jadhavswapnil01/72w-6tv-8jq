import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/net/connectivity_service.dart';
import '../../reminders/remind_on_phone.dart' show remindHint;
import 'assistant_language.dart';
import 'assistant_privacy.dart';
import 'static_answers.dart';
import 'think_filter.dart';

/// Where an answer came from.
enum AnswerSource { online, local, none }

/// One earlier turn of the conversation, handed to whichever backend answers.
@immutable
class HistoryTurn {
  const HistoryTurn({required this.user, required this.text, this.onPhone = false});

  final bool user;
  final String text;

  /// An answer the phone wrote by itself.
  final bool onPhone;
}

/// A piece of an answer: a streamed delta from the backend, or a token from the phone's model.
@immutable
class AssistantChunk {
  const AssistantChunk(this.text, this.source);

  final String text;
  final AnswerSource source;
}

/// The backend assistant (Gemini on the server). Emits text deltas; a backend that cannot stream
/// emits the whole answer as one delta.
abstract interface class OnlineBackend {
  Stream<String> ask(
    String question, {
    List<HistoryTurn> history = const [],
    ShareDecision share = ShareDecision.none,
    Duration firstByte = const Duration(seconds: 45),
    AssistantLanguage? replyLanguage,
  });
}

/// The on-device model with the downloaded city guides.
abstract interface class LocalBackend {
  Future<bool> available();

  /// [personal] false keeps the traveller's health, trip and contacts out of the prompt (an answer
  /// that will be posted to a group chat must not carry them).
  Stream<String> answer(
    String question, {
    List<HistoryTurn> history = const [],
    bool personal = true,
    AssistantLanguage? replyLanguage,
  });
}

const noModelOfflineText =
    'You are offline, and Saarthi has no offline model yet. Download one in On-device AI so Saarthi can answer without internet.';
const noModelUnreachableText =
    'Saarthi could not reach its server, and there is no offline model to answer instead. Try again, or download a model in On-device AI.';
const answerCutShortText =
    '\n\n_The connection dropped, so this answer may be incomplete._';

/// How long the server gets to start answering before the phone's own model takes over (when it
/// has one). Without a local model the phone keeps waiting, as before.
const onlineFirstByteWithFallback = Duration(seconds: 15);
const onlineFirstByteNoFallback = Duration(seconds: 45);

/// Asks the backend first when the phone is online; when it is offline or the backend fails before
/// writing anything, the phone's own model answers. An answer cut off midway is kept, not replaced.
class AssistantRouter {
  AssistantRouter({
    required this.online,
    required this.local,
    required this.isOnline,
    this.onPhone,
  });

  final OnlineBackend online;
  final LocalBackend local;
  final bool Function() isOnline;

  /// What the phone can do by itself when the server cannot be reached, before any model is asked:
  /// the words for it, or null when the question is nothing of that kind.
  final Future<String?> Function(String question, AssistantLanguage? language)? onPhone;

  Stream<AssistantChunk> ask(
    String question, {
    List<HistoryTurn> history = const [],
    ShareDecision share = ShareDecision.none,
    AssistantLanguage? replyLanguage,
  }) async* {
    final tried = isOnline();
    final hasLocal = await local.available();
    if (tried) {
      var wrote = false;
      try {
        await for (final delta in withoutSpeakerLabel(
          online.ask(
            question,
            history: history,
            share: share,
            replyLanguage: replyLanguage,
            firstByte: hasLocal
                ? onlineFirstByteWithFallback
                : onlineFirstByteNoFallback,
          ),
        )) {
          wrote = true;
          yield AssistantChunk(delta, AnswerSource.online);
        }
        return;
      } catch (e) {
        debugPrint('[assistant] online failed (wrote=$wrote): $e');
        // Re-check the server in the background so the "Offline" state catches up.
        unawaited(ConnectivityService.instance.reportUnreachable());
        if (wrote) {
          yield const AssistantChunk(answerCutShortText, AnswerSource.online);
          return;
        }
      }
    }
    if (await onPhone?.call(question, replyLanguage) case final done?) {
      yield AssistantChunk(done, AnswerSource.local);
      return;
    }
    if (!hasLocal) {
      final canned = remindHint(question) ?? StaticAnswers.match(question);
      if (canned != null) {
        yield AssistantChunk(canned, AnswerSource.none);
        return;
      }
      yield AssistantChunk(
        tried ? noModelUnreachableText : noModelOfflineText,
        AnswerSource.none,
      );
      return;
    }
    yield* local
        .answer(question, history: history, replyLanguage: replyLanguage)
        .map((t) => AssistantChunk(t, AnswerSource.local));
  }
}
