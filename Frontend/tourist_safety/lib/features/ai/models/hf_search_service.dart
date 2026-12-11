import 'dart:async';
import 'dart:convert';

import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:http/http.dart' as http;
import 'package:saarthi_core/saarthi_core.dart' show DeviceStats;

import '../engine/edge_ai_runtime.dart';
import 'model_entry.dart';
import 'model_recommender.dart' show runsOn;

/// The chat format a model is installed with, guessed from its repo or file name.
/// llama.cpp reads the GGUF's own template; this matters for MediaPipe and LiteRT-LM.
ModelType guessModelType(String repoOrFile) {
  final n = repoOrFile.toLowerCase().replaceAll('_', '-');
  if (n.contains('functiongemma')) return ModelType.functionGemma;
  if (RegExp(r'gemma-?4').hasMatch(n)) return ModelType.gemma4;
  if (n.contains('gemma')) return ModelType.gemmaIt;
  if (n.contains('deepseek')) return ModelType.deepSeek;
  final qwen = RegExp(r'qwen-?(\d+)(?:\.(\d+))?').firstMatch(n);
  if (qwen != null) {
    final major = int.parse(qwen[1]!);
    final minor = int.tryParse(qwen[2] ?? '') ?? 0;
    if (major > 3 || (major == 3 && minor >= 5)) return ModelType.qwen35;
    return major == 3 ? ModelType.qwen3 : ModelType.qwen;
  }
  if (n.contains('qwen')) return ModelType.qwen;
  if (n.contains('llama')) return ModelType.llama;
  if (n.contains('hammer')) return ModelType.hammer;
  if (RegExp(r'(^|[^a-z])phi-?\d').hasMatch(n)) return ModelType.phi;
  return ModelType.general;
}

class HfRepo {
  const HfRepo({
    required this.id,
    required this.downloads,
    required this.likes,
    required this.gated,
    required this.tags,
  });

  /// `owner/name`.
  final String id;
  final int downloads;
  final int likes;

  /// The license must be accepted on Hugging Face, and the download needs the token.
  final bool gated;
  final List<String> tags;
}

/// One GGUF file in a repo, pinned to the commit it was listed at.
class HfFile {
  const HfFile({
    required this.repo,
    required this.path,
    required this.sizeBytes,
    required this.sha256,
    required this.revision,
    required this.gated,
    this.paramsB,
    this.contextLength,
    this.license,
    this.languages = const [],
    this.arch,
    this.caps = const {},
    this.quant,
    this.recommended = false,
  });

  final String repo;
  final String path;
  final int sizeBytes;
  final String sha256;
  final String revision;
  final bool gated;
  final double? paramsB;
  final int? contextLength;
  final String? license;
  final List<String> languages;
  final String? arch;

  /// From the chat template: `tools` if it renders tool calls, `thinking` if it has a
  /// reasoning block. Vision is not offered: it needs the mmproj file, which is left out.
  final Set<ModelCap> caps;
  final String? quant;
  final bool recommended;

  String get fileName => path.split('/').last;

  HfFile withRecommended(bool v) => HfFile(
    repo: repo,
    path: path,
    sizeBytes: sizeBytes,
    sha256: sha256,
    revision: revision,
    gated: gated,
    paramsB: paramsB,
    contextLength: contextLength,
    license: license,
    languages: languages,
    arch: arch,
    caps: caps,
    quant: quant,
    recommended: v,
  );

  ModelEntry toEntry() => ModelEntry(
    id: repo,
    displayName: fileName.replaceAll(
      RegExp(r'\.gguf$', caseSensitive: false),
      '',
    ),
    family: guessModelType('$repo/$path').name,
    variantId: '$repo/$path',
    sizeBytes: sizeBytes,
    fileType: ModelFileType.gguf,
    modelType: guessModelType('$repo/$path'),
    gated: gated,
    sha256: sha256,
    url:
        'https://huggingface.co/$repo/resolve/$revision/${path.split('/').map(Uri.encodeComponent).join('/')}',
    // Repos reuse names like model-Q4_K_M.gguf; the repo keeps them apart.
    installFilename: '${repo.replaceAll('/', '--')}--$fileName',
    caps: caps,
    meta: {
      if (paramsB != null) 'paramsB': paramsB,
      if (contextLength != null) 'ctx': contextLength,
      if (license != null) 'license': license,
      if (languages.isNotEmpty) 'langs': languages,
      if (arch != null) 'arch': arch,
      if (quant != null) 'quant': quant,
    },
  );
}

class HfSearchException implements Exception {
  const HfSearchException(this.message);

  /// Shown to the user.
  final String message;

  @override
  String toString() => 'HfSearchException: $message';
}

/// Finds GGUF models on Hugging Face for llama.cpp.
class HfSearchService {
  HfSearchService({http.Client? client, String? token})
    : _client = client ?? http.Client(),
      _token =
          token ??
          hfTokenFrom(const String.fromEnvironment('HUGGINGFACE_TOKEN'));

  final http.Client _client;
  final String? _token;

  static const _timeout = Duration(seconds: 15);
  static final _split = RegExp(r'-\d{5}-of-\d{5}\.gguf$', caseSensitive: false);

  /// Hugging Face tasks a chat model is tagged with. A repo tagged with another
  /// task (speech recognition, embeddings) cannot answer; an untagged one may.
  static const chatTasks = {
    'text-generation',
    'image-text-to-text',
    'conversational',
  };

  /// Task tags that mark a repo as not a chat model when it has no pipeline tag
  /// (Qwen3-Embedding's GGUF repo carries only `feature-extraction`).
  static const otherTasks = {
    'feature-extraction',
    'sentence-similarity',
    'text-ranking',
    'text-classification',
    'automatic-speech-recognition',
    'text-to-speech',
  };

  /// GGUF chat repos matching [query], most downloaded first (at most 30).
  Future<List<HfRepo>> search(String query) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    final uri = Uri.https('huggingface.co', '/api/models', {
      'search': q,
      'filter': 'gguf',
      'sort': 'downloads',
      'limit': '30',
    });
    final list = await _get(uri, auth: false) as List;
    return [
      for (final m in list.cast<Map<String, Object?>>())
        if (_isChat(m['pipeline_tag'], m['tags']))
          HfRepo(
            id: m['id']! as String,
            downloads: (m['downloads'] as num?)?.toInt() ?? 0,
            likes: (m['likes'] as num?)?.toInt() ?? 0,
            gated: _gated(m['gated']),
            tags: [...((m['tags'] as List?) ?? const []).cast<String>()],
          ),
    ];
  }

  static bool _isChat(Object? task, Object? tags) => task is String
      ? chatTasks.contains(task)
      : !((tags as List?) ?? const []).any(otherTasks.contains);

  /// The single-file GGUF models in [repo], recommended quantisation first, then smallest
  /// first. Vision projectors (mmproj) and split files are left out: neither runs on its own.
  Future<List<HfFile>> ggufFiles(
    String repo, {
    bool gated = false,
    DeviceStats? device,
  }) async {
    final uri = Uri.https('huggingface.co', '/api/models/$repo', {
      'blobs': 'true',
    });
    final info = await _get(uri, auth: gated) as Map<String, Object?>;
    final revision = info['sha'] as String?;
    if (revision == null)
      throw const HfSearchException(
        'Hugging Face did not say which version of this model to use.',
      );
    final isGated = gated || _gated(info['gated']);

    final gguf = info['gguf'] as Map<String, Object?>?;
    final params = (gguf?['total'] as num?)?.toDouble();
    final template = (gguf?['chat_template'] as String?) ?? '';
    final card = info['cardData'] as Map<String, Object?>?;
    final tags = ((info['tags'] as List?) ?? const [])
        .whereType<String>()
        .toList();
    final license =
        (card?['license'] ??
                tags
                    .where((t) => t.startsWith('license:'))
                    .map((t) => t.substring(8))
                    .firstOrNull)
            as Object?;
    final langRaw = card?['language'];
    final langs = langRaw is String
        ? [langRaw]
        : [...((langRaw as List?) ?? const []).whereType<String>()];
    final caps = <ModelCap>{
      if (RegExp(r'tools|tool_call').hasMatch(template)) ModelCap.tools,
      if (RegExp(r'<think>|enable_thinking').hasMatch(template))
        ModelCap.thinking,
    };

    final files = <HfFile>[];
    for (final s
        in ((info['siblings'] as List?) ?? const [])
            .cast<Map<String, Object?>>()) {
      final path = s['rfilename'] as String? ?? '';
      final name = path.split('/').last.toLowerCase();
      if (!name.endsWith('.gguf') ||
          name.contains('mmproj') ||
          _split.hasMatch(name))
        continue;
      final lfs = s['lfs'] as Map<String, Object?>?;
      final sha = lfs?['sha256'] as String?;
      final size =
          (lfs?['size'] as num?)?.toInt() ?? (s['size'] as num?)?.toInt();
      if (sha == null || size == null)
        continue; // no hash, nothing to check the download against
      files.add(
        HfFile(
          repo: repo,
          path: path,
          sizeBytes: size,
          sha256: sha.toLowerCase(),
          revision: revision,
          gated: isGated,
          paramsB: params == null ? null : params / 1e9,
          contextLength: (gguf?['context_length'] as num?)?.toInt(),
          license: license?.toString(),
          languages: langs,
          arch: gguf?['architecture'] as String?,
          caps: caps,
          quant: quantOf(name),
        ),
      );
    }
    files.sort((a, b) => a.sizeBytes.compareTo(b.sizeBytes));
    return _markRecommended(files, device);
  }

  /// `Q4_K_M`, `IQ4_XS`, `Q8_0`, `BF16`... read from a file name.
  static String? quantOf(String fileName) {
    final m = RegExp(
      r'(IQ\d_[A-Z]+|Q\d_K_[A-Z]|Q\d_K|Q\d_\d|BF16|F16|F32|MXFP4)',
      caseSensitive: false,
    ).firstMatch(fileName);
    return m?[1]?.toUpperCase();
  }

  /// Best size/quality trade for a phone: 4-bit "K-M" first, then the next best that fits.
  static const _preferred = [
    'Q4_K_M',
    'Q4_K_S',
    'IQ4_XS',
    'Q4_0',
    'Q5_K_M',
    'Q5_K_S',
    'Q3_K_M',
    'Q6_K',
    'Q8_0',
  ];

  static List<HfFile> _markRecommended(
    List<HfFile> files,
    DeviceStats? device,
  ) {
    bool fits(HfFile f) => device == null || runsOn(f.toEntry(), device);
    for (final q in _preferred) {
      final i = files.indexWhere((f) => f.quant == q && fits(f));
      if (i < 0) continue;
      final pick = files[i].withRecommended(true);
      return [
        pick,
        for (final (j, f) in files.indexed)
          if (j != i) f,
      ];
    }
    return files;
  }

  static bool _gated(Object? value) => value != null && value != false;

  Future<Object?> _get(Uri uri, {required bool auth}) async {
    final token = _token;
    final http.Response response;
    try {
      response = await _client
          .get(
            uri,
            headers: {
              if (auth && token != null) 'Authorization': 'Bearer $token',
            },
          )
          .timeout(_timeout);
    } on TimeoutException {
      throw const HfSearchException('Hugging Face did not answer. Try again.');
    } on Exception {
      throw const HfSearchException(
        'Could not reach Hugging Face. Check the connection and try again.',
      );
    }
    return switch (response.statusCode) {
      200 => jsonDecode(response.body),
      401 || 403 => throw const HfSearchException(
        'This model needs its license accepted on Hugging Face.',
      ),
      404 => throw const HfSearchException(
        'This model is no longer on Hugging Face.',
      ),
      _ => throw HfSearchException(
        'Hugging Face answered ${response.statusCode}. Try again later.',
      ),
    };
  }
}
