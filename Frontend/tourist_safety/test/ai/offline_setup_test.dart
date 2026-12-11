import 'package:flutter_edge_ai/flutter_edge_ai.dart' show ModelFileType, ModelType;
import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/ai/models/model_entry.dart';
import 'package:tourist_safety/features/ai/offline_setup.dart';

ModelEntry m(String id, String variant, int mb, {bool gated = false}) => ModelEntry(
      id: id,
      displayName: id,
      family: id,
      variantId: '$id/$variant',
      sizeBytes: mb * 1000000,
      fileType: ModelFileType.litertlm,
      modelType: ModelType.general,
      gated: gated,
      sha256: 'a' * 64,
      url: 'https://huggingface.co/x/$id',
      installFilename: '$id-$variant.litertlm',
      caps: const {},
    );

void main() {
  final lfm = m('lfm2.5-230m', 'int4', 177);
  final qwenSmall = m('qwen3-0.6b', 'dynamic-int4', 345);
  final qwenBig = m('qwen3-0.6b', 'standard', 614);
  final gemma1b = m('gemma-3-1b-it', 'q4', 584, gated: true);

  test('starts with the smallest build of the first open starter that fits', () {
    expect(pickStarterModel([lfm, qwenSmall, gemma1b, qwenBig], hasToken: false), qwenSmall);
  });

  test('a gated model needs a token', () {
    expect(pickStarterModel([lfm, gemma1b], hasToken: false), lfm);
    expect(pickStarterModel([lfm, gemma1b], hasToken: true), gemma1b);
  });

  test('none of the starters fit: the smallest open model that does', () {
    final odd = m('smolvlm2-500m', 'generic', 361);
    final oddGated = m('other', 'x', 100, gated: true);
    expect(pickStarterModel([oddGated, odd], hasToken: false), odd);
  });

  test('nothing fits: nothing to start', () {
    expect(pickStarterModel(const [], hasToken: true), isNull);
  });
}
