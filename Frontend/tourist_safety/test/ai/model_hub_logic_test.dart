import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/ai/models/download_policy.dart';
import 'package:tourist_safety/features/ai/models/model_download_manager.dart';
import 'package:tourist_safety/features/ai/models/model_entry.dart';
import 'package:tourist_safety/features/ai/ui/model_hub_logic.dart';

ModelEntry entry(String variantId, {String name = 'Model', String family = 'f', Set<ModelCap> caps = const {}, bool gated = false}) =>
    ModelEntry(
      id: variantId.split('/').first,
      displayName: name,
      family: family,
      variantId: variantId,
      sizeBytes: 1,
      fileType: ModelFileType.litertlm,
      modelType: ModelType.general,
      gated: gated,
      sha256: 'a',
      url: 'u',
      installFilename: 'f',
      caps: caps,
    );

ModelDownloadState state(DownloadPhase phase, {double progress = 0, double? speed, Duration? left, String? error}) =>
    ModelDownloadState('m/v', phase, progress: progress, speedMBps: speed, timeRemaining: left, error: error);

void main() {
  group('filterModels', () {
    final all = [
      entry('gemma-4-e2b-it/gpu', name: 'Gemma 4 E2B', family: 'gemma4', caps: {ModelCap.vision, ModelCap.audio, ModelCap.thinking}),
      entry('qwen3-0.6b/dynamic-int4', name: 'Qwen3 0.6B', family: 'qwen3', caps: {ModelCap.thinking, ModelCap.tools}),
      entry('gemma-3-1b-it/q4', name: 'Gemma 3 1B', family: 'gemma3'),
    ];

    test('no query and no filters keeps everything', () {
      expect(filterModels(all), all);
    });

    test('the query matches name or family, ignoring case and spaces around it', () {
      expect(filterModels(all, query: '  GEMMA ').map((e) => e.family), ['gemma4', 'gemma3']);
      expect(filterModels(all, query: 'qwen3').single.displayName, 'Qwen3 0.6B');
      expect(filterModels(all, query: 'llama'), isEmpty);
    });

    test('every chosen capability is required', () {
      expect(filterModels(all, caps: {ModelCap.thinking}).length, 2);
      expect(filterModels(all, caps: {ModelCap.thinking, ModelCap.vision}).single.family, 'gemma4');
      expect(filterModels(all, query: 'qwen', caps: {ModelCap.vision}), isEmpty);
    });
  });

  test('sizeLabel uses the units the phone shows for storage', () {
    expect(sizeLabel(344671744), '345 MB');
    expect(sizeLabel(1833451520), '1.8 GB');
    expect(sizeLabel(999 * 1000 * 1000), '999 MB');
    expect(sizeLabel(12 * 1000 * 1000 * 1000), '12 GB');
    // City guides are a few hundred KB.
    expect(sizeLabel(115238), '115 KB');
    expect(sizeLabel(999 * 1000), '999 KB');
    expect(sizeLabel(1000 * 1000), '1 MB');
  });

  group('downloadLine', () {
    test('downloading shows percent, speed and time left', () {
      expect(downloadLine(state(DownloadPhase.downloading, progress: 0.42, speed: 3.14, left: const Duration(minutes: 2, seconds: 10))),
          '42% · 3.1 MB/s · 2 min left');
      expect(downloadLine(state(DownloadPhase.downloading, progress: 0.42, speed: 0.4, left: const Duration(seconds: 20))),
          '42% · 0.4 MB/s · less than a minute left');
      expect(downloadLine(state(DownloadPhase.downloading, progress: 0.05, left: const Duration(hours: 1, minutes: 5))),
          '5% · 1 h 5 min left');
      expect(downloadLine(state(DownloadPhase.downloading, progress: 0.05)), '5%');
    });

    test('every other phase reads in plain words', () {
      expect(downloadLine(state(DownloadPhase.none)), '');
      expect(downloadLine(state(DownloadPhase.queued)), 'Starting');
      expect(downloadLine(state(DownloadPhase.waitingForNetwork)), 'Waiting for a connection');
      expect(downloadLine(state(DownloadPhase.paused, progress: 0.42)), 'Paused at 42%');
      expect(downloadLine(state(DownloadPhase.verifying)), 'Checking the file');
      expect(downloadLine(state(DownloadPhase.installing)), 'Setting up');
      expect(downloadLine(state(DownloadPhase.ready)), 'Downloaded');
      expect(downloadLine(state(DownloadPhase.failed, error: 'Gone.')), 'Gone.');
      expect(downloadLine(state(DownloadPhase.failed)), 'The download stopped.');
    });
  });

  test('backendLabel', () {
    expect(backendLabel(PreferredBackend.gpu), 'GPU');
    expect(backendLabel(PreferredBackend.cpu), 'CPU');
    expect(backendLabel(PreferredBackend.npu), 'NPU');
    expect(backendLabel(null), 'Not loaded');
  });

  group('tileAction', () {
    TileAction act(DownloadPhase phase, {bool active = false, bool gatedWithoutToken = false}) =>
        tileAction(state(phase), active: active, gatedWithoutToken: gatedWithoutToken);

    test('a ready embedder is installed, not chosen', () {
      expect(tileAction(state(DownloadPhase.ready), active: false, gatedWithoutToken: false, selectable: false),
          TileAction.installed);
      expect(tileAction(state(DownloadPhase.none), active: false, gatedWithoutToken: false, selectable: false),
          TileAction.download);
    });

    test('follows the download', () {
      expect(act(DownloadPhase.none), TileAction.download);
      expect(act(DownloadPhase.queued), TileAction.pause);
      expect(act(DownloadPhase.waitingForNetwork), TileAction.pause);
      expect(act(DownloadPhase.downloading), TileAction.pause);
      expect(act(DownloadPhase.paused), TileAction.resume);
      expect(act(DownloadPhase.failed), TileAction.retry);
      expect(act(DownloadPhase.verifying), TileAction.busy);
      expect(act(DownloadPhase.installing), TileAction.busy);
    });

    test('a downloaded model can be used; the active one says so', () {
      expect(act(DownloadPhase.ready), TileAction.use);
      expect(act(DownloadPhase.ready, active: true), TileAction.active);
    });

    test('a gated model without a token cannot start', () {
      expect(act(DownloadPhase.none, gatedWithoutToken: true), TileAction.needsAccess);
      expect(act(DownloadPhase.ready, gatedWithoutToken: true), TileAction.use);
    });
  });

  test('fileTypeLabel names the engine', () {
    expect(fileTypeLabel(ModelFileType.litertlm), 'LiteRT-LM');
    expect(fileTypeLabel(ModelFileType.task), 'MediaPipe');
    expect(fileTypeLabel(ModelFileType.binary), 'MediaPipe');
    expect(fileTypeLabel(ModelFileType.gguf), 'GGUF');
    expect(fileTypeLabel(ModelFileType.builtIn), 'Built-in');
    expect(fileTypeLabel(ModelFileType.onnx), 'ONNX');
  });
}
