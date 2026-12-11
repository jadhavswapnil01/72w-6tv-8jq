import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/ai/models/model_catalog_service.dart';
import 'package:tourist_safety/features/ai/models/model_entry.dart';

void main() {
  test('the guide embedder is EmbeddingGemma 2 text 270M, pinned and hashed', () {
    final e = ModelCatalogService.embedderEntry(31)!;
    expect(e.embedder, isTrue);
    expect(e.id, 'embeddinggemma-2-text-270m');
    expect(e.gated, isFalse);
    expect(e.sha256, matches(RegExp(r'^[0-9a-f]{64}$')));
    expect(e.url, startsWith('https://huggingface.co/litert-community/'));
    expect(e.url, isNot(contains('/main/')));
    expect(e.sizeBytes, inInclusiveRange(100000000, 250000000));
  });

  test('no embedder below Android 11 (LiteRT-LM does not run there)', () {
    expect(ModelCatalogService.embedderEntry(29), isNull);
  });

  test('the embedder flag survives saving', () {
    final e = ModelCatalogService.embedderEntry(31)!;
    expect(ModelEntry.fromJson(e.toJson()).embedder, isTrue);
    final llm = ModelCatalogService.mediaPipeEntries.first;
    expect(ModelEntry.fromJson(llm.toJson()).embedder, isFalse);
    // Entries saved before the flag existed read as models.
    expect(ModelEntry.fromJson(llm.toJson()..remove('embedder')).embedder, isFalse);
  });
}
