import 'package:flutter_edge_ai/flutter_edge_ai.dart'
    show ModelFileType, ModelResponse, ModelType, TextResponse, ThinkingResponse;
import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/ai/assistant/local_llm.dart';
import 'package:tourist_safety/features/ai/models/model_entry.dart';

ModelEntry model(ModelType type, {Set<ModelCap> caps = const {}}) => ModelEntry(
      id: 'm',
      displayName: 'M',
      family: 'f',
      variantId: 'm/v',
      sizeBytes: 1,
      fileType: ModelFileType.litertlm,
      modelType: type,
      gated: false,
      sha256: 'a',
      url: 'u',
      installFilename: 'm.litertlm',
      caps: caps,
    );

void main() {
  test('LiteRT-LM and llama.cpp take the system text as an instruction', () {
    for (final type in [ModelFileType.litertlm, ModelFileType.gguf]) {
      final i = modelInput(type, 'Where is a hospital?', 'You are Saarthi.');
      expect(i.system, 'You are Saarthi.');
      expect(i.text, 'Where is a hospital?');
    }
  });

  test('MediaPipe has no system instruction, so it leads the prompt', () {
    final i = modelInput(ModelFileType.task, 'Where is a hospital?', 'You are Saarthi.');
    expect(i.system, isNull);
    expect(i.text, 'You are Saarthi.\n\nWhere is a hospital?');
  });

  test('no system text leaves the prompt alone', () {
    final i = modelInput(ModelFileType.task, 'Hi', null);
    expect((i.system, i.text), (null, 'Hi'));
  });

  group('thinking models', () {
    test('DeepSeek R1 always reasons first: it gets room to finish, and its reasoning is streamed apart', () {
      final turn = turnFor(model(ModelType.deepSeek, caps: {ModelCap.thinking}), contextTokens: 2048);
      expect(turn.maxOutputTokens, greaterThanOrEqualTo(1024), reason: '512 ran out mid-reasoning: no answer at all');
      expect(turn.maxOutputTokens, lessThanOrEqualTo(2048 - 512), reason: 'room is left for the question');
      expect(turn.enableThinking, isTrue);
    });

    test('a model that can think (Qwen3) answers straight away, with the same room in case it reasons anyway', () {
      final turn = turnFor(model(ModelType.qwen3, caps: {ModelCap.thinking}), contextTokens: 2048);
      expect(turn.enableThinking, isFalse);
      expect(turn.maxOutputTokens, greaterThanOrEqualTo(1024));
    });

    test('a model that does not think keeps the short answer', () {
      final turn = turnFor(model(ModelType.gemmaIt), contextTokens: 2048);
      expect((turn.maxOutputTokens, turn.enableThinking), (512, false));
    });

    test('the room never goes past what the context leaves', () {
      final turn = turnFor(model(ModelType.deepSeek, caps: {ModelCap.thinking}), contextTokens: 1024);
      expect(turn.maxOutputTokens, lessThanOrEqualTo(1024 - 512));
      expect(turn.maxOutputTokens, greaterThan(0));
    });

    Stream<ModelResponse> responses(List<ModelResponse> list) => Stream.fromIterable(list);

    test('only the answer is shown; the reasoning is not', () async {
      final answer = await answerOf(responses(const [
        ThinkingResponse('The user wants a hospital. '),
        ThinkingResponse('Nearest is...'),
        TextResponse('Go to City Hospital'),
        TextResponse(', 2 km north.'),
      ])).join();
      expect(answer, 'Go to City Hospital, 2 km north.');
    });

    test('reasoning that used up the room, with no answer, says so instead of failing silently', () async {
      expect(
        answerOf(responses(const [ThinkingResponse('Let me think about this carefully...')])).join(),
        throwsA(isA<ThoughtTooLong>()),
      );
    });

    test('a model that writes its reasoning inline still shows only the answer', () async {
      final answer = await answerOf(responses(const [
        TextResponse('<think>hmm</think>'),
        TextResponse('Call 112.'),
      ])).join();
      expect(answer, 'Call 112.');
    });
  });

  test('the assistant says why when a thinking model ran out, and stays plain otherwise', () {
    expect(answerFailureText(const ThoughtTooLong()), thoughtTooLongText);
    expect(answerFailureText(StateError('engine')), 'Saarthi could not answer that. Try again.');
  });
}
