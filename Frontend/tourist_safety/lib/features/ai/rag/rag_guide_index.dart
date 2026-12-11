import 'package:flutter_edge_ai/flutter_edge_ai.dart' show PreferredBackend;
import 'package:flutter_edge_ai_rag/flutter_edge_ai_rag.dart';
import 'package:flutter_edge_ai_sqlite/flutter_edge_ai_sqlite.dart';

import '../engine/edge_ai_runtime.dart';
import 'city_guides.dart';
import 'kb_chunker.dart';

/// A guide's index in SQLite: EmbeddingGemma vectors plus a text index, searched
/// with both (names and numbers that embeddings miss still match).
class RagGuideIndex implements GuideIndex {
  RagGuideIndex._(this._index);

  final RagIndex _index;

  /// Passages embedded between two writes to disk. A resume restarts at the last write.
  static const checkpointEvery = 25;

  /// Opens (or creates) the index at [location] with the installed embedder.
  /// The profile is bound to the embedder's files ('saarthi-kb@...'): a location
  /// built with another embedder refuses to open.
  static Future<RagGuideIndex> open(
    String location, {
    required PreferredBackend backend,
  }) async {
    await EdgeAiRuntime.ensureInitialized();
    final rag = FlutterEdgeAiRag(
      providers: const [SqliteVectorStoreProvider()],
    );
    final index = await rag.open(
      spec: VectorStoreSpec(
        providerId: 'sqlite',
        location: location,
        enableTextSearch: true,
      ),
      embedder: FlutterEdgeAiActiveEmbedder.forActiveModel(
        namespace: 'saarthi-kb',
        preferredBackend: backend,
      ),
    );
    return RagGuideIndex._(index);
  }

  @override
  Future<void> build(
    List<KbChunk> chunks, {
    int startAt = 0,
    bool Function()? shouldStop,
    void Function(int done, int total)? onProgress,
    Future<void> Function(int done)? onCheckpoint,
  }) async {
    if (startAt == 0) await _index.clear();
    var done = startAt;
    for (var i = startAt; i < chunks.length; i++) {
      if (shouldStop?.call() ?? false) break;
      await _index.add(
        id: chunks[i].id,
        document: EmbeddingInput.text(chunks[i].text),
      );
      done = i + 1;
      onProgress?.call(done, chunks.length);
      if (done % checkpointEvery == 0) {
        await _index.flush();
        await onCheckpoint?.call(done);
      }
      // Give the UI thread a turn between passages.
      await Future<void>.delayed(Duration.zero);
    }
    await _index.flush();
    await onCheckpoint?.call(done);
  }

  @override
  Future<List<String>> search(String query, int topK) async => [
    for (final hit in await _index.searchHybrid(text: query, topK: topK))
      hit.id,
  ];

  @override
  Future<void> dispose() => _index.dispose();
}
