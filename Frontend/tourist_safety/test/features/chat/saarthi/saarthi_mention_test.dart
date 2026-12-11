import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/ai/assistant/assistant_language.dart';
import 'package:tourist_safety/features/ai/assistant/assistant_router.dart';
import 'package:tourist_safety/features/ai/assistant/local_llm.dart'
    show ThoughtTooLong;
import 'package:tourist_safety/features/chat/data/chat_models.dart';
import 'package:tourist_safety/features/chat/saarthi/local_responder.dart';
import 'package:tourist_safety/features/chat/saarthi/mention.dart';

class FakeLocal implements LocalBackend {
  FakeLocal({
    this.has = true,
    this.reply = const [' Bus 12 ', 'from the square. '],
    this.error,
  });
  final bool has;
  final List<String> reply;
  final Object? error;
  final questions = <String>[];

  @override
  Future<bool> available() async => has;

  @override
  Stream<String> answer(
    String question, {
    List<HistoryTurn> history = const [],
    bool personal = true,
    AssistantLanguage? replyLanguage,
  }) async* {
    questions.add(question);
    for (final r in reply) {
      yield r;
    }
    if (error case final e?) throw e;
  }
}

ChatMessage line(String id, String from, String? name, String body, int at) =>
    ChatMessage(
      id: id,
      conversationId: 'g-1',
      senderId: from,
      senderName: name,
      kind: ChatKind.text,
      body: body,
      origin: ChatOrigin.mesh,
      createdAt: at,
      state: DeliveryState.received,
    );

void main() {
  test('a mention is a chosen @saarthi as its own word, in any case', () {
    expect(mentionsSaarthi('@\u2060saarthi which bus?'), isTrue);
    expect(mentionsSaarthi('Hey @\u2060Saarthi, help'), isTrue);
    expect(mentionsSaarthi('ask @\u2060SAARTHI'), isTrue);
    expect(
      mentionsSaarthi('@saarthi which bus?'),
      isFalse,
      reason: 'typed, not chosen from the suggestions',
    );
    expect(mentionsSaarthi('mail me@\u2060saarthi.in'), isFalse);
    expect(mentionsSaarthi('@\u2060saarthix'), isFalse);
    expect(mentionsSaarthi('saarthi knows'), isFalse);
    expect(mentionsSaarthi(null), isFalse);
  });

  group('offline answers', () {
    final trigger = line(
      't-1',
      'me',
      null,
      '@\u2060saarthi which bus goes to the fort?',
      500,
    );
    final recent = [
      line('a', 'ravi', 'Ravi', 'Where do we meet?', 100),
      trigger,
    ];

    test(
      'with a model, the phone answers as Saarthi, in reply to the mention',
      () async {
        final local = FakeLocal();
        final r = LocalChatResponder(
          local: local,
          meId: 'me',
          now: () => 400,
          newId: () => 'ai-1',
        );
        final m = await r.respond(trigger, recent);
        expect(m.kind, ChatKind.ai);
        expect(m.origin, ChatOrigin.localAi);
        expect(m.body, 'Bus 12 from the square.');
        expect(m.replyTo, 't-1');
        expect(m.senderId, 'me');
        expect(m.conversationId, 'g-1');
        expect(
          m.createdAt,
          greaterThan(trigger.createdAt),
          reason: 'shown after the question',
        );
        expect(local.questions.single, contains('Ravi: Where do we meet?'));
        expect(
          local.questions.single,
          contains('You: @saarthi which bus goes to the fort?'),
        );
      },
    );

    test(
      'without a model, a note says how to get one (and that Saarthi answers once back online)',
      () async {
        final m = await LocalChatResponder(
          local: FakeLocal(has: false),
          meId: 'me',
        ).respond(trigger, recent);
        expect(m.kind, ChatKind.system);
        expect(m.body, saarthiNoModelNote);
        expect(m.state, DeliveryState.received);
      },
    );

    test(
      'a model that thought until it ran out says so, rather than promising an answer online',
      () async {
        final m = await LocalChatResponder(
          local: FakeLocal(reply: const [], error: const ThoughtTooLong()),
          meId: 'me',
        ).respond(trigger, recent);
        expect(m.kind, ChatKind.system);
        expect(m.body, saarthiThoughtTooLongNote);
        expect(m.body, isNot(saarthiLaterNote));
      },
    );

    test('a model that says nothing leaves the same note', () async {
      final m = await LocalChatResponder(
        local: FakeLocal(reply: const ['  ']),
        meId: 'me',
      ).respond(trigger, recent);
      expect(m.kind, ChatKind.system);
    });
  });
}
