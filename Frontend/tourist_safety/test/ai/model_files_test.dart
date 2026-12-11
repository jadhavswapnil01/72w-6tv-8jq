import 'dart:io';

import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/ai/models/model_entry.dart';
import 'package:tourist_safety/features/ai/models/model_files.dart';

void main() {
  test('sha256OfFile hashes the whole file, streamed', () async {
    final dir = await Directory.systemTemp.createTemp('saarthi_sha');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/abc.bin')..writeAsStringSync('abc');
    expect(await sha256OfFile(file.path), 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
    expect(await fileMatches(file.path, 'BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD'), isTrue);
    expect(await fileMatches(file.path, '0' * 64), isFalse);
    expect(await fileMatches('${dir.path}/missing.bin', '0' * 64), isFalse);
  });

  test('a ModelEntry survives a save and load', () {
    const entry = ModelEntry(
      id: 'gemma-4-e2b-it',
      displayName: 'Gemma 4 E2B',
      family: 'gemma4',
      variantId: 'gemma-4-e2b-it/npu-sm8750',
      sizeBytes: 3000000000,
      fileType: ModelFileType.litertlm,
      modelType: ModelType.gemma4,
      gated: true,
      sha256: 'ab',
      url: 'https://huggingface.co/x/resolve/r/f.litertlm',
      installFilename: 'f.litertlm',
      caps: {ModelCap.vision, ModelCap.audio},
      npuSoc: 'SM8750',
    );
    final back = ModelEntry.fromJson(entry.toJson());
    expect(back, entry);
    expect(back.displayName, entry.displayName);
    expect(back.family, entry.family);
    expect(back.sizeBytes, entry.sizeBytes);
    expect(back.fileType, ModelFileType.litertlm);
    expect(back.modelType, ModelType.gemma4);
    expect(back.gated, isTrue);
    expect(back.url, entry.url);
    expect(back.installFilename, entry.installFilename);
    expect(back.caps, {ModelCap.vision, ModelCap.audio});
    expect(back.npuSoc, 'SM8750');
  });
}
