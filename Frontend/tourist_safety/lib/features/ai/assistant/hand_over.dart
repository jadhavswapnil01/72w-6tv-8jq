// lib/features/ai/assistant/hand_over.dart
//
// What the phone answered without internet belongs to the chat: with their next question online the server gets it, or "the hotel you told me
// about" is unknown there. But an answer written on the phone may hold what they do not share: a condition, a contact, their plan, where they
// were. Such an answer stays here; of it the server only learns that there was one.
import 'package:flutter/foundation.dart';

import 'alone.dart' show isOfPlan;
import 'assistant_models.dart';
import 'assistant_privacy.dart';
import 'assistant_router.dart';
import 'chat_memory.dart' show saysAgain;
import 'chat_v2.dart' show isNoAnswer;
import 'user_context.dart';

/// Stands for an answer that stays on the phone.
const keptHere = 'Answered on my phone without internet.';

final _noWord = RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true);

/// Which answers of the phone may go to the server.
@immutable
class HandOver {
  const HandOver({this.always = const {}, this.me = UserContext.empty});

  /// What they share for good. What is asked about each time was not asked for these answers.
  final Set<ShareCategory> always;
  final UserContext me;

  static Future<HandOver> load() async {
    final privacy = AssistantPrivacy.instance;
    await privacy.load();
    return HandOver(
      always: {for (final c in ShareCategory.values) if (privacy.modeOf(c) == ShareMode.always) c},
      me: await UserContextService.instance.load(),
    );
  }

  bool may(String question, String answer) {
    if (asksAboutContacts(question) || classify(question).any((c) => !always.contains(c))) return false;
    if (!always.contains(ShareCategory.itinerary) && isOfPlan(answer)) return false;
    String plain(String t) => ' ${t.toLowerCase().split(_noWord).where((w) => w.isNotEmpty).join(' ')} ';
    final said = plain(answer);
    bool names(Iterable<String> what) => what.map(plain).any((w) => w.trim().isNotEmpty && said.contains(w));
    return !names(me.contacts.map((c) => c.name)) && (always.contains(ShareCategory.health) || !names(me.conditions));
  }

  /// The last turns as they go to the server.
  List<HistoryTurn> history(List<HistoryTurn> turns) => [
    for (final (i, t) in turns.indexed)
      t.onPhone && !may(i > 0 && turns[i - 1].user ? turns[i - 1].text : '', t.text) ? HistoryTurn(user: false, text: keptHere, onPhone: true) : t,
  ];

  /// The same for [answered], what the phone answered since the server's last answer, for the server to keep with the chat.
  List<Map<String, Object?>> aside(List<(AssistantMessage, AssistantMessage)> answered) => [
    for (final (q, a) in answered)
      if (may(q.text, a.text))
        for (final m in [q, a])
          {
            'role': m.fromUser ? 'user' : 'assistant',
            'text': _short(redact(m.text)),
            'at': DateTime.fromMillisecondsSinceEpoch(m.createdAt).toUtc().toIso8601String(),
          },
  ];

  static String _short(String t) => t.length > 4000 ? t.substring(0, 4000) : t;
}

/// The questions the phone answered by itself since the server's last answer, oldest first.
List<(AssistantMessage, AssistantMessage)> answeredHere(List<AssistantMessage> messages, {required int upTo, int most = 30}) {
  final out = <(AssistantMessage, AssistantMessage)>[];
  for (var i = (upTo < messages.length ? upTo : messages.length) - 1; i > 0 && out.length < most; i--) {
    final a = messages[i], q = messages[i - 1];
    if (a.fromUser || !q.fromUser || a.failed || a.streaming || a.text.trim().isEmpty || a.text == stoppedText) continue;
    if (a.source == AnswerSource.online) break;
    if (a.source == AnswerSource.local && !isNoAnswer(a.depth) && !saysAgain(a)) out.add((q, a));
  }
  return out.reversed.toList();
}
