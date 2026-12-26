import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saarthi_core/src/messages.g.dart' show DeviceStats, SaarthiCoreHostApi;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tourist_safety/core/push/fcm_token_sync.dart';
import 'package:tourist_safety/features/ai/engine/active_model.dart';
import 'package:tourist_safety/features/ai/models/model_entry.dart';

class MemoryStore implements StringStore {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

class FakeLoaded implements LoadedModel {
  FakeLoaded(this.backend, this.maxTokens);
  @override
  final PreferredBackend? backend;
  @override
  final int maxTokens;
  bool closed = false;
  @override
  InferenceModel get model => throw UnimplementedError();
  @override
  Future<void> close() async => closed = true;
}

class FakeRuntime implements ModelRuntime {
  final activated = <String>[];
  final opened = <int>[];
  final backends = <PreferredBackend>[];
  Completer<void>? gate;
  Object? failWith;
  final loaded = <FakeLoaded>[];

  @override
  Future<void> activate(ModelEntry entry) async => activated.add(entry.variantId);

  @override
  Future<LoadedModel> open(ModelEntry entry, {required int maxTokens, required PreferredBackend backend}) async {
    opened.add(maxTokens);
    backends.add(backend);
    await gate?.future;
    if (failWith != null) throw failWith!;
    final m = FakeLoaded(backend, maxTokens);
    loaded.add(m);
    return m;
  }
}

ModelEntry entry(String variantId, {ModelFileType fileType = ModelFileType.litertlm, String file = 'f.litertlm'}) => ModelEntry(
      id: variantId.split('/').first,
      displayName: 'Model $variantId',
      family: 'f',
      variantId: variantId,
      sizeBytes: 100,
      fileType: fileType,
      modelType: ModelType.general,
      gated: false,
      sha256: 'a',
      url: 'u',
      installFilename: file,
      caps: const {},
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // A phone with 6 GB of memory.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(
      const BasicMessageChannel('dev.flutter.pigeon.saarthi_core.SaarthiCoreHostApi.getDeviceStats', SaarthiCoreHostApi.pigeonChannelCodec),
      (_) async => [
        DeviceStats(
          totalRamBytes: 6 << 30,
          availRamBytes: 2 << 30,
          totalStorageBytes: 64 << 30,
          freeStorageBytes: 16 << 30,
          batteryPercent: 80,
          charging: false,
          powerSave: false,
          dataSaver: false,
          sdkInt: 31,
          manufacturer: 'Any',
          model: 'Phone',
          bleSupported: true,
          bleExtendedAdvertising: false,
          bleCodedPhy: false,
          bleMaxAdvertisingDataLength: 31,
        ),
      ],
    );
  });

  late MemoryStore store;
  late FakeRuntime runtime;
  late ActiveModel active;

  setUp(() {
    store = MemoryStore();
    runtime = FakeRuntime();
    active = ActiveModel(runtime: runtime, store: store);
  });

  test('nothing chosen yet', () async {
    await active.restore();
    expect(active.state.value.status, ActiveStatus.none);
    expect(active.state.value.entry, isNull);
  });

  test('select activates and remembers the model; restore brings it back unloaded', () async {
    await active.select(entry('a/1'));
    expect(runtime.activated, ['a/1']);
    expect(active.state.value.status, ActiveStatus.notLoaded);

    final again = ActiveModel(runtime: runtime, store: store);
    await again.restore();
    expect(again.state.value.entry?.variantId, 'a/1');
    expect(again.state.value.status, ActiveStatus.notLoaded);
  });

  test('load opens the model once for concurrent callers and reports where it runs', () async {
    await active.select(entry('a/1'));
    runtime.gate = Completer<void>();
    final first = active.load();
    final second = active.load();
    await pumpEventQueue();
    expect(active.state.value.status, ActiveStatus.loading); // still opening: the gate is shut
    runtime.gate!.complete();
    expect(identical(await first, await second), isTrue);
    expect(runtime.opened, [2048]);
    // GPU drivers can kill the process (Adreno 618, Android 12: SIGSEGV in AdrenoOsLib),
    // and the guardian shares it, so models run on the CPU.
    expect(runtime.backends, [PreferredBackend.cpu]);
    expect(active.state.value.status, ActiveStatus.ready);
    expect(active.state.value.backend, PreferredBackend.cpu);
    expect(active.state.value.contextTokens, 2048);
  });

  test('a failed load shows an error and the next load tries again', () async {
    await active.select(entry('a/1'));
    runtime.failWith = StateError('no gpu');
    await expectLater(active.load(), throwsStateError);
    expect(active.state.value.status, ActiveStatus.error);
    expect(active.state.value.error, isNotEmpty);
    runtime.failWith = null;
    await active.load();
    expect(active.state.value.status, ActiveStatus.ready);
  });

  test('choosing another model closes the loaded one', () async {
    await active.select(entry('a/1'));
    await active.load();
    await active.select(entry('b/2'));
    expect(runtime.loaded.single.closed, isTrue);
    expect(active.state.value.entry?.variantId, 'b/2');
    expect(active.state.value.status, ActiveStatus.notLoaded);
  });

  test('load without a chosen model fails plainly', () async {
    await expectLater(active.load(), throwsA(isA<NoActiveModel>()));
  });

  test('clear forgets the model', () async {
    await active.select(entry('a/1'));
    await active.load();
    await active.clear();
    expect(runtime.loaded.single.closed, isTrue);
    expect(active.state.value.status, ActiveStatus.none);
    final again = ActiveModel(runtime: runtime, store: store);
    await again.restore();
    expect(again.state.value.entry, isNull);
  });

  test('contextFor: MediaPipe files keep their compiled cache length, capped at 2048', () {
    expect(contextFor(entry('a/1')), 2048);
    expect(contextFor(entry('t/1', fileType: ModelFileType.task, file: 'X_multi-prefill-seq_q8_ekv1280.task')), 1280);
    expect(contextFor(entry('t/2', fileType: ModelFileType.task, file: 'X_q8_ekv4096.task')), 2048);
    expect(contextFor(entry('t/3', fileType: ModelFileType.task, file: 'gemma3-1b-it-int4.task')), 1024);
    expect(contextFor(entry('g/1', fileType: ModelFileType.gguf, file: 'x.gguf')), 2048);
  });
}
