import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/ai/assistant/assistant_language.dart';
import 'package:tourist_safety/features/ai/assistant/assistant_privacy.dart';
import 'package:tourist_safety/features/ai/assistant/assistant_router.dart';

class FakeOnline implements OnlineBackend {
  FakeOnline({this.fail = false});
  final bool fail;
  int calls = 0;
  @override
  Stream<String> ask(
    String question, {
    List<HistoryTurn> history = const [],
    ShareDecision share = ShareDecision.none,
    Duration firstByte = const Duration(seconds: 45),
    AssistantLanguage? replyLanguage,
  }) async* {
    calls++;
    if (fail) throw Exception('502');
    yield 'online: $question';
  }
}

class FakeLocal implements LocalBackend {
  FakeLocal({this.ready = true});
  final bool ready;
  int calls = 0;
  @override
  Future<bool> available() async => ready;
  @override
  Stream<String> answer(
    String question, {
    List<HistoryTurn> history = const [],
    bool personal = true,
    AssistantLanguage? replyLanguage,
  }) {
    calls++;
    return Stream.fromIterable(['local ', 'answer']);
  }
}

Future<List<AssistantChunk>> ask(AssistantRouter r) => r.ask('Where is a hospital?').toList();

void main() {
  test('online first when connected', () async {
    final online = FakeOnline(), local = FakeLocal();
    final out = await ask(AssistantRouter(online: online, local: local, isOnline: () => true));
    expect(out.map((c) => c.text).join(), 'online: Where is a hospital?');
    expect(out.every((c) => c.source == AnswerSource.online), isTrue);
    expect(local.calls, 0);
  });

  test('falls back to the phone when the backend fails', () async {
    final local = FakeLocal();
    final out = await ask(AssistantRouter(online: FakeOnline(fail: true), local: local, isOnline: () => true));
    expect(out.map((c) => c.text).join(), 'local answer');
    expect(out.every((c) => c.source == AnswerSource.local), isTrue);
  });

  test('offline goes straight to the phone', () async {
    final online = FakeOnline();
    final out = await ask(AssistantRouter(online: online, local: FakeLocal(), isOnline: () => false));
    expect(out.map((c) => c.text).join(), 'local answer');
    expect(online.calls, 0);
  });

  test('offline without a model says how to get one', () async {
    final out = await ask(AssistantRouter(online: FakeOnline(), local: FakeLocal(ready: false), isOnline: () => false));
    expect(out.single.source, AnswerSource.none);
    expect(out.single.text, noModelOfflineText);
    expect(noModelOfflineText, contains('On-device AI'));
  });

  test('backend down and no model says both', () async {
    final out = await ask(AssistantRouter(online: FakeOnline(fail: true), local: FakeLocal(ready: false), isOnline: () => true));
    expect(out.single.source, AnswerSource.none);
    expect(out.single.text, noModelUnreachableText);
  });
}
