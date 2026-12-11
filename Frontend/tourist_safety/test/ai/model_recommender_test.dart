import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:flutter_edge_ai_litertlm/flutter_edge_ai_litertlm.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:tourist_safety/features/ai/models/model_catalog_service.dart';
import 'package:tourist_safety/features/ai/models/model_entry.dart';
import 'package:tourist_safety/features/ai/models/model_recommender.dart';

const _mib = 1024 * 1024;
const _gib = 1024 * _mib;

DeviceStats phone({int ramBytes = 6 * _gib, int sdk = 31, String? soc = 'SM7150', int freeBytes = 40 * _gib}) =>
    DeviceStats(
      totalRamBytes: ramBytes,
      availRamBytes: ramBytes ~/ 2,
      totalStorageBytes: 128 * _gib,
      freeStorageBytes: freeBytes,
      batteryPercent: 80,
      charging: false,
      powerSave: false,
      dataSaver: false,
      sdkInt: sdk,
      manufacturer: 'Xiaomi',
      model: 'POCO X3',
      socModel: soc,
      bleSupported: true,
      bleExtendedAdvertising: true,
      bleCodedPhy: true,
      bleMaxAdvertisingDataLength: 1650,
    );

ModelEntry entry(String variantId, int sizeBytes, {ModelFileType fileType = ModelFileType.litertlm, String? npuSoc}) =>
    ModelEntry(
      id: variantId.split('/').first,
      displayName: variantId,
      family: 'test',
      variantId: variantId,
      sizeBytes: sizeBytes,
      fileType: fileType,
      modelType: ModelType.general,
      gated: false,
      sha256: 'x',
      url: 'https://huggingface.co/x/resolve/r/$variantId',
      installFilename: '${variantId.replaceAll('/', '_')}.bin',
      caps: const {},
      npuSoc: npuSoc,
    );

void main() {
  final catalog = [
    entry('gemma-4-e2b-it/generic', 2588147712),
    entry('qwen3-0.6b/dynamic-int4', 344671744),
    entry('gemma-3n-e2b-it/generic', 3655827456),
    entry('gemma-3-1b-it/q4-ekv4096', 584417280),
    entry('gemma-4-e2b-it/npu-sm8750', 3000000000, npuSoc: 'SM8750'),
    entry('gemma-3-1b-it/npu-sm8850', 693747712, npuSoc: 'SM8850'),
    entry('deepseek-r1-distill-qwen-1.5b/q8-ekv4096', 1833451520),
    entry('gemma3-1b-int4/task', 555000000, fileType: ModelFileType.task),
  ];

  test('a 6 GB API 31 SM7150 phone gets the models that fit, smallest first', () {
    final ids = recommend(catalog, phone()).map((e) => e.variantId).toList();
    expect(ids, [
      'qwen3-0.6b/dynamic-int4',
      'gemma3-1b-int4/task',
      'gemma-3-1b-it/q4-ekv4096',
      'deepseek-r1-distill-qwen-1.5b/q8-ekv4096',
    ]);
  });

  test('a model needs size x 1.2 + 300 MB within half the RAM', () {
    // 2588147712 x 1.2 + 300 MiB = 3.21 GiB: over half of 6 GiB, within half of 8 GiB.
    expect(recommend(catalog, phone()).map((e) => e.variantId), isNot(contains('gemma-4-e2b-it/generic')));
    expect(recommend(catalog, phone(ramBytes: 8 * _gib)).map((e) => e.variantId), contains('gemma-4-e2b-it/generic'));
  });

  test('an NPU build only for its own SoC', () {
    expect(recommend(catalog, phone()).where((e) => e.npuSoc != null), isEmpty);
    expect(recommend(catalog, phone(ramBytes: 12 * _gib, soc: 'sm8850')).map((e) => e.variantId),
        contains('gemma-3-1b-it/npu-sm8850'));
    expect(recommend(catalog, phone(ramBytes: 12 * _gib, soc: null)).where((e) => e.npuSoc != null), isEmpty);
  });

  test('LiteRT-LM files need API 30; MediaPipe runs below it', () {
    final ids = recommend(catalog, phone(sdk: 29)).map((e) => e.variantId).toList();
    expect(ids, ['gemma3-1b-int4/task']);
  });

  test('the file plus 300 MB must fit in free storage', () {
    final small = [entry('qwen3-0.6b/dynamic-int4', 344671744)];
    expect(recommend(small, phone(freeBytes: 600 * _mib)), isEmpty);
    expect(recommend(small, phone(freeBytes: 700 * _mib)), hasLength(1));
  });

  test('the real LiteRT-LM catalog offers Qwen3 0.6B int4 to the test phone', () {
    final entries = ModelCatalogService.entriesFrom(LiteRtLmModels.all, runsHere: (_) => true);
    final qwen = entries.firstWhere((e) => e.variantId == 'qwen3-0.6b/dynamic-int4');
    expect(qwen.fileType, ModelFileType.litertlm);
    expect(qwen.sizeBytes, 344671744);
    expect(qwen.url, startsWith('https://huggingface.co/litert-community/Qwen3-0.6B/resolve/'));
    expect(qwen.sha256, hasLength(64));

    final picked = recommend(entries, phone());
    expect(picked.map((e) => e.variantId), contains('qwen3-0.6b/dynamic-int4'));
    expect(picked.where((e) => e.npuSoc != null || e.sizeBytes > 3 * _gib), isEmpty);
    final sizes = picked.map((e) => e.sizeBytes).toList();
    expect(sizes, [...sizes]..sort());
  });

  test('below API 30 the catalog is the pinned MediaPipe list', () {
    final entries = const ModelCatalogService().all(29);
    expect(entries, isNotEmpty);
    for (final e in entries) {
      expect(e.fileType, ModelFileType.task, reason: e.variantId);
      expect(e.sha256, matches(RegExp(r'^[0-9a-f]{64}$')), reason: e.variantId);
      expect(e.url, matches(RegExp(r'^https://huggingface\.co/[^/]+/[^/]+/resolve/[0-9a-f]{40}/')), reason: e.variantId);
    }
    expect(recommend(entries, phone(sdk: 29, ramBytes: 3 * _gib)).map((e) => e.id), contains('gemma-3-270m-it'));
  });

  test('function-calling-only models are not offered for chat', () {
    final entries = ModelCatalogService.entriesFrom(LiteRtLmModels.all, runsHere: (_) => true);
    expect(entries.where((e) => e.modelType == ModelType.functionGemma), isEmpty);
    expect(entries.map((e) => e.id), isNot(contains('functiongemma-270m-it')));
  });
}
