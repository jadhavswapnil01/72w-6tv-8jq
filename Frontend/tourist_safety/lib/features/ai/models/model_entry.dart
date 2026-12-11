import 'package:flutter/foundation.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart';

/// What a model can do besides text.
enum ModelCap { vision, audio, thinking, tools }

/// One downloadable model file: a catalog build, a pinned MediaPipe file or a
/// Hugging Face search result.
@immutable
class ModelEntry {
  const ModelEntry({
    required this.id,
    required this.displayName,
    required this.family,
    required this.variantId,
    required this.sizeBytes,
    required this.fileType,
    required this.modelType,
    required this.gated,
    required this.sha256,
    required this.url,
    required this.installFilename,
    required this.caps,
    this.npuSoc,
    this.embedder = false,
    this.meta = const {},
  });

  /// The model, shared by its variants: `qwen3-0.6b`.
  final String id;
  final String displayName;

  /// For grouping and search: `qwen3`, `gemma3`.
  final String family;

  /// Unique: `<model id>/<build>`, e.g. `qwen3-0.6b/dynamic-int4`.
  final String variantId;
  final int sizeBytes;

  /// Picks the engine (LiteRT-LM, MediaPipe, llama.cpp).
  final ModelFileType fileType;
  final ModelType modelType;

  /// Needs a Hugging Face token and an accepted license.
  final bool gated;

  /// Lower-case hex SHA-256 of the file, checked after download.
  final String sha256;
  final String url;

  /// The file name the model is stored and installed under.
  final String installFilename;
  final Set<ModelCap> caps;

  /// The SoC an NPU build is compiled for; null for a build that runs anywhere.
  final String? npuSoc;

  /// An embedding model (installed with `installEmbedder`, used for city guides),
  /// not a chat model.
  final bool embedder;

  /// Extra facts: `ctx` (context tokens), `license`, `paramsB`, `langs`, `arch`, `quant`.
  final Map<String, Object?> meta;

  Map<String, Object?> toJson() => {
    'id': id,
    'displayName': displayName,
    'family': family,
    'variantId': variantId,
    'sizeBytes': sizeBytes,
    'fileType': fileType.name,
    'modelType': modelType.name,
    'gated': gated,
    'sha256': sha256,
    'url': url,
    'installFilename': installFilename,
    'caps': [for (final c in caps) c.name],
    'npuSoc': npuSoc,
    'embedder': embedder,
    'meta': meta,
  };

  factory ModelEntry.fromJson(Map<String, Object?> json) => ModelEntry(
    id: json['id']! as String,
    displayName: json['displayName']! as String,
    family: json['family']! as String,
    variantId: json['variantId']! as String,
    sizeBytes: (json['sizeBytes']! as num).toInt(),
    fileType: ModelFileType.values.byName(json['fileType']! as String),
    modelType: ModelType.values.byName(json['modelType']! as String),
    gated: json['gated']! as bool,
    sha256: json['sha256']! as String,
    url: json['url']! as String,
    installFilename: json['installFilename']! as String,
    caps: {
      for (final c in (json['caps']! as List))
        ModelCap.values.byName(c as String),
    },
    npuSoc: json['npuSoc'] as String?,
    embedder: json['embedder'] as bool? ?? false,
    meta: (json['meta'] as Map?)?.cast<String, Object?>() ?? const {},
  );

  ModelEntry copyWith({
    String? url,
    bool? gated,
    Set<ModelCap>? caps,
    Map<String, Object?>? meta,
  }) => ModelEntry(
    id: id,
    displayName: displayName,
    family: family,
    variantId: variantId,
    sizeBytes: sizeBytes,
    fileType: fileType,
    modelType: modelType,
    gated: gated ?? this.gated,
    sha256: sha256,
    url: url ?? this.url,
    installFilename: installFilename,
    caps: caps ?? this.caps,
    npuSoc: npuSoc,
    embedder: embedder,
    meta: meta ?? this.meta,
  );

  @override
  bool operator ==(Object other) =>
      other is ModelEntry &&
      other.variantId == variantId &&
      other.sha256 == sha256;

  @override
  int get hashCode => Object.hash(variantId, sha256);

  @override
  String toString() => 'ModelEntry($variantId, $sizeBytes B)';
}
