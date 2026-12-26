import 'dart:async' show unawaited;
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:saarthi_core/saarthi_core.dart' show DeviceStats, SaarthiCore;

import '../../../core/device/device_stats.dart' show nominalRamGb;
import '../../../core/push/fcm_token_sync.dart' show StringStore;
import '../../../core/storage/prefs_string_store.dart';
import '../models/model_download_manager.dart';
import '../models/model_entry.dart';
import '../models/remote_catalog.dart';
import 'backend_policy.dart';
import 'edge_ai_runtime.dart';
import 'memory_room.dart';
import 'model_lifecycle.dart';

enum ActiveStatus { none, notLoaded, loading, ready, error }

/// The model the assistant uses and whether it is in memory.
@immutable
class ActiveModelState {
  const ActiveModelState({
    this.entry,
    this.status = ActiveStatus.none,
    this.backend,
    this.contextTokens,
    this.error,
  });

  final ModelEntry? entry;
  final ActiveStatus status;

  /// Where the loaded model runs; null until it is loaded.
  final PreferredBackend? backend;
  final int? contextTokens;

  /// Why loading failed, in the user's terms.
  final String? error;
}

/// A model in memory.
abstract interface class LoadedModel {
  PreferredBackend? get backend;
  int get maxTokens;
  InferenceModel get model;
  Future<void> close();
}

/// Makes a downloaded model the engine's active one and opens it.
abstract interface class ModelRuntime {
  Future<void> activate(ModelEntry entry);
  Future<LoadedModel> open(
    ModelEntry entry, {
    required int maxTokens,
    required PreferredBackend backend,
  });
}

/// Default backend. The one actually used comes from [BackendPolicy.choose].
/// Models run on the CPU. LiteRT-LM tries the GPU first by default, and on some
/// drivers that kills the process instead of failing (Poco X3, Adreno 618, Android 12:
/// SIGSEGV in the driver's AdrenoOsLib thread), which would also stop the guardian
/// running in the same process. Small models run well on the CPU (XNNPACK).
const modelBackend = PreferredBackend.cpu;

class NoActiveModel implements Exception {
  const NoActiveModel();
  @override
  String toString() =>
      'No on-device model is chosen. Download one in On-device AI.';
}

/// The context window a model is opened with: prompt, history and answer together.
/// MediaPipe files are compiled for a fixed cache (`ekv1280`). Others get 2048 on small
/// phones, 3072 from 8 GB and 4096 from 12 GB of RAM (the LiteRT-LM bundles of Qwen3 0.6B and
/// Gemma 4 E2B support 4096), never above the model's own limit (`meta['ctx']`). With little free memory ([tight]) it is [tightWindow].
int contextFor(ModelEntry entry, {DeviceStats? device, bool tight = false}) {
  var cap = 2048;
  if (tight) {
    cap = tightWindow;
  } else if (device != null) {
    final gb = nominalRamGb(device.totalRamBytes);
    cap = gb >= 12 ? 4096 : (gb >= 8 ? 3072 : 2048);
  }
  final declared = entry.meta['ctx'];
  if (declared is num && declared > 0 && declared < cap) cap = declared.toInt();
  if (entry.fileType != ModelFileType.task) return cap;
  final ekv = RegExp(
    r'ekv(\d+)',
    caseSensitive: false,
  ).firstMatch(entry.installFilename);
  if (ekv == null) return 1024;
  final tokens = int.parse(ekv[1]!);
  return tokens < cap ? tokens : cap;
}

/// The one active on-device model: chosen in the model hub, loaded on first use by
/// the assistant or shortly before ([warm]), closed when another is chosen and when [ModelLifecycle] says so.
class ActiveModel {
  ActiveModel({required this._runtime, required this._store});

  static final instance = ActiveModel(
    runtime: EdgeModelRuntime(),
    store: PrefsStringStore(),
  );

  static const _key = 'ai_active_model';

  final ModelRuntime _runtime;
  final StringStore _store;
  final state = ValueNotifier(const ActiveModelState());
  LoadedModel? _loaded;
  Future<LoadedModel>? _loading;
  Future<void>? _restored;
  Future<void>? _closing;

  /// Reads the saved choice once.
  Future<void> restore() => _restored ??= () async {
    await BackendPolicy.instance.recoverFromCrash();
    unawaited(RemoteCatalog.instance.start());
    final saved = await _store.read(_key);
    if (saved == null || saved.isEmpty) return;
    try {
      final entry = ModelEntry.fromJson(
        jsonDecode(saved) as Map<String, Object?>,
      );
      state.value = ActiveModelState(
        entry: entry,
        status: ActiveStatus.notLoaded,
      );
    } catch (e) {
      debugPrint('[ai] saved model unreadable: $e');
    }
  }();

  Future<void> select(ModelEntry entry) async {
    await restore();
    await _unload();
    await _runtime.activate(entry);
    await _store.write(_key, jsonEncode(entry.toJson()));
    state.value = ActiveModelState(
      entry: entry,
      status: ActiveStatus.notLoaded,
    );
    debugPrint('[ai] active model: ${entry.variantId}');
  }

  /// The active model in memory, loading it first if needed (single-flight). [keep]: how long it stays although nobody is in the chat.
  Future<LoadedModel> load({Duration? keep}) async {
    await restore();
    await _closing;
    final model = _loaded ?? await (_loading ??= _open().whenComplete(() => _loading = null));
    ModelLifecycle.instance.opened(this, unload, keep: keep);
    return model;
  }

  /// A question is on its way: it is loaded by the time that is written. Not when loading just failed, nor to save the battery, nor where
  /// memory is short: most answers come without it.
  Future<void> warm() async {
    await restore();
    if (state.value.status != ActiveStatus.notLoaded) return;
    try {
      final device = await SaarthiCore.getDeviceStats(), entry = state.value.entry;
      if (device.powerSave || entry == null) return;
      if (memoryRoom(entry, device, ranOut: await MemoryWatch.instance.ranOut(entry)) != MemoryRoom.enough) {
        debugPrint('[ai] not loaded ahead: ${device.availRamBytes >> 20} MB free, it needs about ${needsMb(entry)}');
        return;
      }
      if (state.value.status == ActiveStatus.notLoaded) await load();
    } catch (e) {
      debugPrint('[ai] not loaded ahead: $e');
    }
  }

  Future<LoadedModel> _open() async {
    final entry = state.value.entry;
    if (entry == null) throw const NoActiveModel();
    state.value = ActiveModelState(entry: entry, status: ActiveStatus.loading);
    final started = DateTime.now();
    var backend = PreferredBackend.cpu;
    try {
      final (room, device) = await MemoryWatch.instance.make(entry, also: ModelLifecycle.instance.freeOthers);
      if (room == MemoryRoom.none) throw const NotEnoughMemory();
      await MemoryWatch.instance.opened(entry);
      backend = await BackendPolicy.instance.choose(
        entry,
        device,
        RemoteCatalog.instance.current.value,
      );
      await BackendPolicy.instance.beginTrial(
        entry,
        backend,
      ); // cleared after the first token
      final model = await _runtime.open(
        entry,
        maxTokens: contextFor(entry, device: device, tight: room == MemoryRoom.tight),
        backend: backend,
      );
      _loaded = model;
      state.value = ActiveModelState(
        entry: entry,
        status: ActiveStatus.ready,
        backend: model.backend,
        contextTokens: model.maxTokens,
      );
      debugPrint(
        '[ai] loaded ${entry.variantId} on ${model.backend?.name} in ${DateTime.now().difference(started).inMilliseconds} ms, window ${model.maxTokens}, ${device.availRamBytes >> 20} MB were free',
      );
      return model;
    } catch (e) {
      debugPrint(
        '[ai] load failed for ${entry.variantId} on ${backend.name}: $e',
      );
      await BackendPolicy.instance
          .abandonTrial(); // an exception is not a native crash
      await MemoryWatch.instance.closed();
      // It is only a matter of now: the next question tries again.
      if (e is NotEnoughMemory) {
        state.value = ActiveModelState(entry: entry, status: ActiveStatus.notLoaded, error: notEnoughMemoryText);
        rethrow;
      }
      state.value = ActiveModelState(
        entry: entry,
        status: ActiveStatus.error,
        error: backend == PreferredBackend.cpu
            ? 'This model would not start on this phone. Try again, or choose a smaller model.'
            : 'This model would not start in GPU mode. Turn off Faster mode and try again.',
      );
      rethrow;
    }
  }

  /// Frees the model's memory; it loads again on next use.
  Future<void> unload() async {
    await _unload();
    final entry = state.value.entry;
    state.value = ActiveModelState(
      entry: entry,
      status: entry == null ? ActiveStatus.none : ActiveStatus.notLoaded,
    );
  }

  /// Forgets the choice (the model was removed).
  Future<void> clear() async {
    await restore();
    await _unload();
    await _store.write(_key, '');
    state.value = const ActiveModelState();
  }

  /// Never while it writes: the running answer is ended first, and a question that comes meanwhile waits for the closing.
  Future<void> _unload() async {
    await ModelLifecycle.instance.quiet();
    await (_closing ??= _close().whenComplete(() => _closing = null));
  }

  Future<void> _close() async {
    final loading = _loading;
    if (loading != null) {
      try {
        await loading;
      } catch (_) {}
    }
    final loaded = _loaded;
    _loaded = null;
    ModelLifecycle.instance.closed(this);
    await loaded?.close();
    if (loaded != null) await MemoryWatch.instance.closed();
    // A model that was opened and closed cleanly did not crash the process.
    if (loaded != null) await BackendPolicy.instance.confirmed();
  }
}

/// [ModelRuntime] on flutter_edge_ai.
class EdgeModelRuntime implements ModelRuntime {
  @override
  Future<void> activate(ModelEntry entry) async {
    final path = await ModelDownloadManager.instance.pathFor(entry);
    await EdgeAiRuntime.ensureInitialized();
    await FlutterEdgeAi.installModel(
      modelType: entry.modelType,
      fileType: entry.fileType,
    ).fromFile(path).install();
  }

  @override
  Future<LoadedModel> open(
    ModelEntry entry, {
    required int maxTokens,
    required PreferredBackend backend,
  }) async {
    // The engine keeps one active model; make sure it is this one.
    await activate(entry);
    // A model that can see must be loaded with its vision encoder: the engine is built once, and a photo
    // sent to one built without it fails ("visionBackend: null"). Text-only models skip the encoder, which
    // costs memory. Three photos per question, the most the picker lets through.
    final sees = entry.caps.contains(ModelCap.vision);
    final model = await FlutterEdgeAi.getActiveModel(
      maxTokens: maxTokens,
      preferredBackend: backend,
      supportImage: sees ? true : null,
      maxNumImages: sees ? 3 : null,
    );
    return _EdgeLoaded(model);
  }
}

class _EdgeLoaded implements LoadedModel {
  _EdgeLoaded(this.model);

  @override
  final InferenceModel model;

  @override
  PreferredBackend? get backend => model.activeBackend;

  @override
  int get maxTokens => model.maxTokens;

  @override
  Future<void> close() => model.close();
}
