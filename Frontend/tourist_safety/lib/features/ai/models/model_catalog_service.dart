import 'package:flutter/foundation.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:flutter_edge_ai_litertlm/flutter_edge_ai_litertlm.dart';

import '../ui/model_hub_logic.dart' show sizeLabel;
import 'model_entry.dart';

/// Every model Saarthi offers for download: the LiteRT-LM catalog (Android 11+)
/// and, below Android 11, a short list of MediaPipe `.task` files. Every file is
/// pinned to a Hugging Face commit and checked against its SHA-256.
class ModelCatalogService {
  const ModelCatalogService();

  /// The full list for a phone on [sdkInt] ("All models").
  List<ModelEntry> all(int sdkInt) =>
      sdkInt >= 30 ? entriesFrom(LiteRtLmModels.all) : mediaPipeEntries;

  /// Debug only: prints every build this runtime offers. Call once from ModelHubScreen.initState
  /// under `assert(() { ModelCatalogService.debugDump(sdk); return true; }());`
  /// and send me the output, so the Fastest-tier ids and quality table can be exact.
  static void debugDump(int sdkInt) {
    for (final e in const ModelCatalogService().all(sdkInt)) {
      debugPrint(
        '[catalog] ${e.id} | ${e.variantId} | ${sizeLabel(e.sizeBytes)} | ${e.modelType.name} | '
        'caps=${e.caps.map((c) => c.name).join(",")} | gated=${e.gated} | npu=${e.npuSoc}',
      );
    }
  }

  /// The chat LLM builds of [models] that this runtime can run ([runsHere]: the
  /// package lists backends for the variant here; an NPU build without the
  /// vendor's dispatch has none). Built-in models have no file, and
  /// function-calling-only models (FunctionGemma) cannot chat; both are left out.
  static List<ModelEntry> entriesFrom(
    List<CatalogModel> models, {
    bool Function(CatalogVariant variant) runsHere = _hasBackendHere,
  }) => [
    for (final model in models)
      for (final variant in model.variants)
        if (variant is InferenceVariant &&
            variant.file != null &&
            variant.modelType != ModelType.functionGemma &&
            runsHere(variant))
          _entry(model, variant),
  ];

  static bool _hasBackendHere(CatalogVariant variant) =>
      variant.backendsHere.isNotEmpty;

  /// What turns a question into numbers so the guides on the phone are found by meaning (../rag/guide_vectors.dart):
  /// EmbeddingGemma 2 text 270M (open, carries its own tokenizer), the model the server filed them with. LiteRT-LM only, so none below
  /// Android 11, where guides are searched by keyword.
  static ModelEntry? embedderEntry(int sdkInt) {
    if (sdkInt < 30) return null;
    const model = LiteRtEmbedders.embeddinggemma2Text270m;
    final variant = model.generic;
    final file = variant.model;
    return ModelEntry(
      id: model.id,
      displayName: 'Guide search',
      family: 'embeddinggemma',
      variantId: variant.id,
      sizeBytes: file.sizeBytes,
      fileType: ModelFileType.litertlm,
      modelType: ModelType.general,
      gated: file.gated,
      sha256: file.sha256.toLowerCase(),
      url: file.url,
      installFilename: file.installFilename,
      caps: const {},
      embedder: true,
    );
  }

  static ModelEntry _entry(CatalogModel model, InferenceVariant variant) {
    final file = variant.file!;
    return ModelEntry(
      id: model.id,
      displayName: model.displayName,
      family: model.family,
      variantId: variant.id,
      sizeBytes: file.sizeBytes,
      fileType: variant.fileType,
      modelType: variant.modelType,
      gated: file.gated,
      sha256: file.sha256.toLowerCase(),
      url: file.url,
      installFilename: file.installFilename,
      caps: {
        if (variant.supportsImage) ModelCap.vision,
        if (variant.supportsAudio) ModelCap.audio,
        if (variant.supportsThinking) ModelCap.thinking,
        if (variant.supportsFunctionCalls) ModelCap.tools,
      },
      npuSoc: variant.npuTarget?.socModel,
    );
  }

  /// MediaPipe builds for phones below Android 11, where LiteRT-LM does not run.
  /// Revisions and hashes read from the Hugging Face API on 2026-12-03.
  static final List<ModelEntry> mediaPipeEntries = [
    _task(
      id: 'gemma-3-270m-it',
      name: 'Gemma 3 270M',
      family: 'gemma3',
      repo: 'litert-community/gemma-3-270m-it',
      revision: '9d2093270fb5aa49a986b49b5779d763dde7b630',
      file: 'gemma3-270m-it-q8.task',
      size: 303950933,
      sha256:
          '0f7147f1c22eaf758b819bbf7841793e4c90096c9352cde7fbe5c631f2265ef5',
      type: ModelType.gemmaIt,
      gated: true,
    ),
    _task(
      id: 'qwen2.5-0.5b-instruct',
      name: 'Qwen2.5 0.5B',
      family: 'qwen2.5',
      repo: 'litert-community/Qwen2.5-0.5B-Instruct',
      revision: '49bfd323c25c9dae2118906e1f3ffd16e0729b13',
      file: 'Qwen2.5-0.5B-Instruct_multi-prefill-seq_q8_ekv1280.task',
      size: 546660344,
      sha256:
          'e608953f169aeb1bd7b9155fec2559825e08453fc209b84eda3a781ed0452fd2',
      type: ModelType.qwen,
    ),
    _task(
      id: 'gemma-3-1b-it',
      name: 'Gemma 3 1B',
      family: 'gemma3',
      repo: 'litert-community/Gemma3-1B-IT',
      revision: 'a9bd85643f05cdb1e5cd5af7ba4e74b0e8210ca0',
      file: 'gemma3-1b-it-int4.task',
      size: 554661243,
      sha256:
          'e3d981c01aeaaac69a84ffa0d4be13281b3176731063f1bea1c9fe6887bd9dee',
      type: ModelType.gemmaIt,
      gated: true,
    ),
    _task(
      id: 'tinyllama-1.1b-chat',
      name: 'TinyLlama 1.1B',
      family: 'llama',
      repo: 'litert-community/TinyLlama-1.1B-Chat-v1.0',
      revision: '7ad278008521e0c4c78192550a698d87a22f395c',
      file: 'TinyLlama-1.1B-Chat-v1.0_multi-prefill-seq_q8_ekv1280.task',
      size: 1148331545,
      sha256:
          '0f09dc7f792bb8d49b6629effaee3ed1a99e4506b082cd353471bdf391dee053',
      type: ModelType.llama,
    ),
    _task(
      id: 'qwen2.5-1.5b-instruct',
      name: 'Qwen2.5 1.5B',
      family: 'qwen2.5',
      repo: 'litert-community/Qwen2.5-1.5B-Instruct',
      revision: '60257f9f1d00ca1f24cc5ce3b829b4139be1ca2b',
      file: 'Qwen2.5-1.5B-Instruct_multi-prefill-seq_q8_ekv1280.task',
      size: 1597913616,
      sha256:
          '8d867a7c93a6acf2892f08e0174e2f6f351ad256b7e3cfb6d6cd9c89794b42e0',
      type: ModelType.qwen,
    ),
    _task(
      id: 'deepseek-r1-distill-qwen-1.5b',
      name: 'DeepSeek R1 Distill 1.5B',
      family: 'deepseek',
      repo: 'litert-community/DeepSeek-R1-Distill-Qwen-1.5B',
      revision: '1e4af2ff557cbb7b7ff12ff4b0a7a1fac1f126a5',
      file: 'DeepSeek-R1-Distill-Qwen-1.5B_multi-prefill-seq_q8_ekv1280.task',
      size: 1861094737,
      sha256:
          '31e6e3fdcb846e20e34f9f51b584f272b0869bf50bfd74dd2da03740854531f7',
      type: ModelType.deepSeek,
      caps: const {ModelCap.thinking},
    ),
  ];

  static ModelEntry _task({
    required String id,
    required String name,
    required String family,
    required String repo,
    required String revision,
    required String file,
    required int size,
    required String sha256,
    required ModelType type,
    bool gated = false,
    Set<ModelCap> caps = const {},
  }) => ModelEntry(
    id: id,
    displayName: name,
    family: family,
    variantId: '$id/task',
    sizeBytes: size,
    fileType: ModelFileType.task,
    modelType: type,
    gated: gated,
    sha256: sha256,
    url:
        'https://huggingface.co/$repo/resolve/$revision/${Uri.encodeComponent(file)}',
    installFilename: file,
    caps: caps,
  );
}
