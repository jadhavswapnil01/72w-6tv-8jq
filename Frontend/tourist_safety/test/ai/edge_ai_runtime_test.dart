import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/ai/engine/edge_ai_runtime.dart';

void main() {
  group('EdgeAiRuntime.ensureInitialized', () {
    tearDown(EdgeAiRuntime.resetForTesting);

    test('initialises once for concurrent callers', () async {
      var calls = 0;
      Future<void> init() async {
        calls++;
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }

      await Future.wait([
        EdgeAiRuntime.ensureInitialized(init: init),
        EdgeAiRuntime.ensureInitialized(init: init),
      ]);
      await EdgeAiRuntime.ensureInitialized(init: init);
      expect(calls, 1);
    });

    test('a failed initialisation is retried by the next caller', () async {
      var calls = 0;
      Future<void> failing() async {
        calls++;
        throw StateError('no');
      }

      await expectLater(EdgeAiRuntime.ensureInitialized(init: failing), throwsStateError);
      await EdgeAiRuntime.ensureInitialized(init: () async => calls++);
      expect(calls, 2);
    });
  });

  group('enginesFor', () {
    test('LiteRT-LM only from API 30, the others everywhere', () {
      expect(enginesFor(29), [EdgeEngine.mediapipe, EdgeEngine.llama, EdgeEngine.builtIn]);
      expect(enginesFor(26), isNot(contains(EdgeEngine.litertlm)));
    });

    test('LiteRT-LM comes first where it runs', () {
      expect(enginesFor(30), [EdgeEngine.litertlm, EdgeEngine.mediapipe, EdgeEngine.llama, EdgeEngine.builtIn]);
      expect(enginesFor(36).first, EdgeEngine.litertlm);
    });
  });

  test('hfTokenFrom: blank means no token', () {
    expect(hfTokenFrom(''), isNull);
    expect(hfTokenFrom('   '), isNull);
    expect(hfTokenFrom(' hf_abc '), 'hf_abc');
  });
}
