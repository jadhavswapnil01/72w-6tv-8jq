import 'package:flutter/foundation.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:flutter_edge_ai_builtin_ai/flutter_edge_ai_builtin_ai.dart';
import 'package:flutter_edge_ai_embeddings/flutter_edge_ai_embeddings.dart';
import 'package:flutter_edge_ai_litertlm/flutter_edge_ai_litertlm.dart';
import 'package:flutter_edge_ai_llama/flutter_edge_ai_llama.dart';
import 'package:flutter_edge_ai_mediapipe/flutter_edge_ai_mediapipe.dart';
import 'package:saarthi_core/saarthi_core.dart';

import '../models/hf_token_store.dart';

/// The inference engines Saarthi registers.
enum EdgeEngine { litertlm, mediapipe, llama, builtIn }

/// Engines for a phone on [sdkInt]. LiteRT-LM (`.litertlm`, and the embedders RAG
/// uses) needs Android 11 (API 30); MediaPipe `.task`, llama.cpp GGUF and the
/// phone's own model (Gemini Nano) run from Saarthi's floor, API 26.
List<EdgeEngine> enginesFor(int sdkInt) => [
  if (sdkInt >= 30) EdgeEngine.litertlm,
  EdgeEngine.mediapipe,
  EdgeEngine.llama,
  EdgeEngine.builtIn,
];

/// The Hugging Face token for gated models, or null when none was built in.
String? hfTokenFrom(String raw) {
  final token = raw.trim();
  return token.isEmpty ? null : token;
}

/// Starts flutter_edge_ai on first AI use, not at app start: most launches never
/// touch the model, so they never pay for it.
abstract final class EdgeAiRuntime {
  static Future<void>? _ready;

  /// The engines registered by the last successful start (empty before).
  static List<EdgeEngine> engines = const [];

  /// Single-flight: concurrent callers share one start; a failed start is retried
  /// by the next caller.
  static Future<void> ensureInitialized({Future<void> Function()? init}) {
    return _ready ??= (init ?? _initialize)().catchError((Object e) {
      _ready = null;
      throw e;
    });
  }

  static Future<void> _initialize() async {
    final sdk = (await SaarthiCore.getDeviceStats()).sdkInt;
    final selected = enginesFor(sdk);
    final liteRt = selected.contains(EdgeEngine.litertlm);
    await FlutterEdgeAi.initialize(
      huggingFaceToken: hfTokenFrom(
        (await HfTokenStore.read()) ??
            (kReleaseMode
                ? ''
                : const String.fromEnvironment('HUGGINGFACE_TOKEN')),
      ),
      inferenceEngines: [
        for (final engine in selected)
          switch (engine) {
            EdgeEngine.litertlm => const LiteRtLmEngine(
              thinkingTokenBudget: 512,
            ),
            EdgeEngine.mediapipe => const MediaPipeEngine(),
            EdgeEngine.llama => const LlamaEngineProvider(),
            EdgeEngine.builtIn => const BuiltInAiEngine(),
          },
      ],
      embeddingBackends: [if (liteRt) const LiteRtEmbeddingBackend()],
      embeddingTokenizers: [if (liteRt) const GemmaEmbeddingTokenizers()],
    );
    engines = selected;
    debugPrint(
      '[ai] edge runtime ready on API $sdk: ${selected.map((e) => e.name).join(', ')}',
    );
  }

  @visibleForTesting
  static void resetForTesting() {
    _ready = null;
    engines = const [];
  }
}
