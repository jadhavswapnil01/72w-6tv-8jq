import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../engine/edge_ai_runtime.dart';
import 'download_notifier.dart';
import 'download_policy.dart';
import 'hf_token_store.dart';
import 'model_entry.dart';
import 'model_files.dart';

/// One model download as the UI shows it.
@immutable
class ModelDownloadState {
  const ModelDownloadState(
    this.variantId,
    this.phase, {
    this.progress = 0,
    this.speedMBps,
    this.timeRemaining,
    this.error,
  });

  final String variantId;
  final DownloadPhase phase;

  /// 0..1 while downloading; 1 once the file is complete.
  final double progress;
  final double? speedMBps;
  final Duration? timeRemaining;

  /// Why it failed, in the user's terms ([phase] is [DownloadPhase.failed]).
  final String? error;

  bool get active => switch (phase) {
    DownloadPhase.queued ||
    DownloadPhase.waitingForNetwork ||
    DownloadPhase.downloading ||
    DownloadPhase.verifying ||
    DownloadPhase.installing => true,
    _ => false,
  };

  @override
  String toString() =>
      'ModelDownloadState($variantId, ${phase.name}, ${(progress * 100).round()}%)';
}

/// Downloads models with background_downloader's Transfer API: resumable, 10
/// retries, held while offline (and off Wi-Fi under Data Saver), 4 parallel chunks
/// for big files, user-initiated (UIDT) on Android 14+, with a progress
/// notification. A finished file is checked against its SHA-256 and installed into
/// flutter_edge_ai. Downloads that finish while Saarthi is closed are checked and
/// installed at the next start.
class ModelDownloadManager {
  ModelDownloadManager._();
  static final instance = ModelDownloadManager._();

  static const _entriesKey = 'ai_download_entries';
  static const _deletedKey = 'ai_deleted_entries';
  static const _readyKey = 'ai_ready_models';
  static const _directory = 'models';

  final FileDownloader _downloader = FileDownloader.scoped('saarthi_models');
  final _changes = StreamController<ModelDownloadState>.broadcast();
  final _states = <String, ModelDownloadState>{};
  final _entries = <String, ModelEntry>{};
  final _deleted = <ModelEntry>[];
  final _ready = <String>{};
  final _bound = <String, VoidCallback>{};
  final _finishing = <String>{};
  final _meters = <String, SpeedMeter>{};
  Future<void>? _started;

  /// Picks up downloads from earlier runs. Safe to call more than once.
  Future<void> initialize() =>
      _started ??= _initialize().catchError((Object e) {
        _started = null;
        throw e;
      });

  Future<void> _initialize() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_entriesKey);
    if (saved != null) {
      for (final json
          in (jsonDecode(saved) as List).cast<Map<String, Object?>>()) {
        final entry = ModelEntry.fromJson(json);
        _entries[entry.variantId] = entry;
      }
    }
    final gone = prefs.getString(_deletedKey);
    if (gone != null) {
      try {
        for (final json
            in (jsonDecode(gone) as List).cast<Map<String, Object?>>()) {
          _deleted.add(ModelEntry.fromJson(json));
        }
      } catch (e) {
        debugPrint('[models] deleted list unreadable: $e');
      }
    }
    _ready.addAll(prefs.getStringList(_readyKey) ?? const []);
    // Foreground service: no 9-minute WorkManager limit, survives MIUI's background kills.
    await _downloader.configure(globalConfig: [(Config.runInForeground, true)]);
    await _downloader.start(autoCleanDatabase: true);
    for (final transfer in _downloader.transfers.all()) {
      _bind(transfer);
    }
    unawaited(_recoverFinishedFiles());
    debugPrint(
      '[models] downloads ready: ${_ready.length} installed, ${_bound.length} tracked',
    );
  }

  /// Variants downloaded, checked and installed.
  Set<String> get readyIds => Set.unmodifiable(_ready);

  /// Downloads on their way now (waiting for the network included).
  Iterable<ModelDownloadState> get activeDownloads => _states.values.where((s) => s.active);

  /// Every state change of every download (not a snapshot). `DownloadEvents` listens to this.
  Stream<ModelDownloadState> get changes => _changes.stream;

  /// The model a download was started for, if this manager knows it.
  ModelEntry? entryFor(String variantId) => _entries[variantId];

  /// Every installed model and embedder.
  /// Models the traveller removed, newest first (the hub's "Deleted" list, to download again).
  List<ModelEntry> get deletedEntries => List.unmodifiable(_deleted);

  Future<void> _saveDeleted() async =>
      (await SharedPreferences.getInstance()).setString(
        _deletedKey,
        jsonEncode([for (final e in _deleted) e.toJson()]),
      );

  Future<void> _rememberDeleted(ModelEntry entry) async {
    _deleted
      ..removeWhere((e) => e.variantId == entry.variantId)
      ..insert(0, entry);
    if (_deleted.length > 12) _deleted.removeRange(12, _deleted.length);
    await _saveDeleted();
  }

  /// Models downloaded or being downloaded, newest first (the hub's "Recent downloads").
  List<ModelEntry> get recentEntries =>
      _entries.values.toList().reversed.take(6).toList();

  List<ModelEntry> get readyEntries => [for (final id in _ready) ?_entries[id]];

  ModelDownloadState current(String variantId) =>
      _states[variantId] ??
      ModelDownloadState(
        variantId,
        _ready.contains(variantId) ? DownloadPhase.ready : DownloadPhase.none,
        progress: _ready.contains(variantId) ? 1 : 0,
      );

  /// The state of [variantId] now and on every change.
  Stream<ModelDownloadState> watch(String variantId) {
    StreamSubscription<ModelDownloadState>? sub;
    late final StreamController<ModelDownloadState> out;
    out = StreamController<ModelDownloadState>(
      onListen: () async {
        sub = _changes.stream
            .where((s) => s.variantId == variantId)
            .listen(out.add);
        await initialize();
        // The snapshot is always the latest state, so it can follow any change.
        if (!out.isClosed) out.add(current(variantId));
      },
      onCancel: () => sub?.cancel(),
    );
    return out.stream;
  }

  Future<void> start(ModelEntry entry) async {
    await initialize();
    final id = entry.variantId;
    if (_ready.contains(id) || (current(id).active)) return;
    if (_deleted.any((e) => e.variantId == id)) {
      _deleted.removeWhere((e) => e.variantId == id);
      unawaited(_saveDeleted());
    }
    _entries
      ..remove(id)
      ..[id] = entry; // newest last, so it leads "Recent downloads"
    await _saveEntries();
    final stats = await SaarthiCore.getDeviceStats();
    final wifiOnly =
        stats.dataSaver ||
        ((await SharedPreferences.getInstance()).getBool(
              wifiOnlyDownloadsKey,
            ) ??
            false);
    final token =
        (await HfTokenStore.read()) ??
        (kReleaseMode ? '' : const String.fromEnvironment('HUGGINGFACE_TOKEN'));
    final task = _taskFor(entry, wifiOnly: wifiOnly, token: hfTokenFrom(token));
    _emit(ModelDownloadState(id, DownloadPhase.queued));
    final transfer = await _downloader.transfers.getOrStart(task);
    _bind(transfer);
    debugPrint(
      '[models] start $id (${entry.sizeBytes} B, parallel ${useParallel(entry.sizeBytes)}, wifiOnly $wifiOnly)',
    );
  }

  /// Where [entry]'s file is (or will be) stored.
  Future<String> pathFor(ModelEntry entry) =>
      _taskFor(entry, wifiOnly: false).filePath();

  Future<void> pause(String variantId) async {
    await _downloader.transfers.forId(variantId)?.pause();
  }

  /// Continues a paused download; one that cannot resume starts again.
  Future<void> resume(String variantId) async {
    final transfer = _downloader.transfers.forId(variantId);
    if (transfer == null || !await transfer.resume()) await retry(variantId);
  }

  /// Stops the download and removes the partial file.
  Future<void> cancel(String variantId) async {
    final transfer = _downloader.transfers.forId(variantId);
    await transfer?.cancel();
    _unbind(variantId);
    final entry = _entries.remove(variantId);
    await _saveEntries();
    if (entry != null) await _deleteFile(entry);
    _emit(ModelDownloadState(variantId, DownloadPhase.none));
  }

  /// Starts a failed (or unresumable) download again.
  Future<void> retry(String variantId) async {
    final entry = _entries[variantId];
    if (entry == null) return;
    await _downloader.transfers.forId(variantId)?.cancel();
    _unbind(variantId);
    _states.remove(variantId);
    await start(entry);
  }

  /// Uninstalls [entry] from the engine and deletes its file.
  Future<void> remove(ModelEntry entry) async {
    try {
      await EdgeAiRuntime.ensureInitialized();
      if (entry.embedder) {
        await FlutterEdgeAi.uninstallEmbedder();
      } else {
        await FlutterEdgeAi.uninstallModel(entry.installFilename);
      }
    } catch (e) {
      debugPrint('[models] uninstall ${entry.variantId}: $e');
    }
    await forget(entry.variantId);
    debugPrint('[models] removed ${entry.variantId}');
  }

  /// Forgets an installed model's download (after the model hub removes the model).
  Future<void> forget(String variantId) async {
    _ready.remove(variantId);
    _states.remove(variantId);
    final entry = _entries.remove(variantId);
    await _saveEntries();
    if (entry != null) {
      await _rememberDeleted(entry);
      await _deleteFile(entry);
    }
    _emit(ModelDownloadState(variantId, DownloadPhase.none));
  }

  Task _taskFor(ModelEntry entry, {required bool wifiOnly, String? token}) {
    final parallel = useParallel(entry.sizeBytes);
    final notification = TaskNotificationConfig(
      running: TaskNotification(
        'Downloading ${entry.displayName}',
        notificationBody(parallel: parallel),
      ),
      // Shown by the downloader itself when the file arrives, even if the Dart side is not running.
      complete: TaskNotification(
        '${entry.displayName} downloaded',
        'Open Saarthi to start using it',
      ),
      paused: TaskNotification(
        '${entry.displayName} paused',
        'Open Saarthi to continue',
      ),
      error: TaskNotification(
        '${entry.displayName} did not download',
        'Open Saarthi to try again',
      ),
      progressBar: true,
    );
    const hints = {TransferHint.userInitiated, TransferHint.largeFile};
    final headers = headersFor(entry, token);
    if (parallel) {
      return ParallelDownloadTask(
        taskId: entry.variantId,
        url: entry.url,
        chunks: 4,
        filename: entry.installFilename,
        headers: headers,
        directory: _directory,
        baseDirectory: BaseDirectory.applicationSupport,
        updates: Updates.statusAndProgress,
        requiresWiFi: wifiOnly,
        retries: 10,
        allowPause: true,
        priority: 0,
        displayName: entry.displayName,
        transferHints: hints,
        notificationConfig: notification,
        stallTimeout: const Duration(seconds: 30),
      );
    }
    return DownloadTask(
      taskId: entry.variantId,
      url: entry.url,
      filename: entry.installFilename,
      headers: headers,
      directory: _directory,
      baseDirectory: BaseDirectory.applicationSupport,
      updates: Updates.statusAndProgress,
      requiresWiFi: wifiOnly,
      retries: 10,
      allowPause: true,
      priority: 0,
      displayName: entry.displayName,
      transferHints: hints,
      notificationConfig: notification,
      stallTimeout: const Duration(seconds: 30),
    );
  }

  void _bind(Transfer transfer) {
    final id = transfer.task.taskId;
    if (_bound.containsKey(id)) return;
    void update() {
      if (_ready.contains(id) || _finishing.contains(id)) return;
      final status = transfer.statusNotifier.value;
      final phase = phaseFor(
        status,
        held: transfer.holdReasonNotifier.value != TransferHoldReason.none,
      );
      switch (phase) {
        case DownloadPhase.verifying:
          unawaited(_finish(transfer));
        case DownloadPhase.failed:
          final code = switch (transfer.exceptionNotifier.value) {
            TaskHttpException(:final httpResponseCode) => httpResponseCode,
            _ => null,
          };
          _emit(
            ModelDownloadState(
              id,
              phase,
              progress: _progress(transfer),
              error: failureText(code),
            ),
          );
        default:
          // Our own measure: the library's speed is wrong for parallel downloads.
          final meter = _meters.putIfAbsent(id, SpeedMeter.new);
          final progress = _progress(transfer);
          final size = _entries[id]?.sizeBytes ?? 0;
          final rate =
              phase == DownloadPhase.downloading && progress > 0 && size > 0
              ? meter.sample((progress * size).round(), size, DateTime.now())
              : null;
          if (phase != DownloadPhase.downloading) meter.reset();
          _emit(
            ModelDownloadState(
              id,
              phase,
              progress: progress,
              speedMBps: rate?.mbps,
              timeRemaining: rate?.remaining,
            ),
          );
      }
    }

    final notifiers = <Listenable>[
      transfer.statusNotifier,
      transfer.progressNotifier,
      transfer.holdReasonNotifier,
      transfer.exceptionNotifier,
    ];
    final listen = Listenable.merge(notifiers);
    listen.addListener(update);
    _bound[id] = () => listen.removeListener(update);
    update();
  }

  void _unbind(String variantId) {
    _bound.remove(variantId)?.call();
    _meters.remove(variantId);
    _downloader.transfers.remove(variantId);
  }

  static double _progress(Transfer transfer) =>
      (transfer.progressNotifier.value ?? 0).clamp(0.0, 1.0);

  /// Checks the finished file and installs it into flutter_edge_ai.
  Future<void> _finish(Transfer transfer) async {
    final id = transfer.task.taskId;
    final entry = _entries[id];
    if (entry == null) {
      _emit(
        ModelDownloadState(id, DownloadPhase.failed, error: failureText(null)),
      );
      return;
    }
    await _finishFile(entry, await transfer.task.filePath());
  }

  Future<void> _finishFile(ModelEntry entry, String path) async {
    final id = entry.variantId;
    if (!_finishing.add(id)) return;
    try {
      _emit(ModelDownloadState(id, DownloadPhase.verifying, progress: 1));
      if (!await fileMatches(path, entry.sha256)) {
        debugPrint('[models] $id failed its checksum');
        await _deleteFile(entry);
        _unbind(id);
        _emit(
          ModelDownloadState(
            id,
            DownloadPhase.failed,
            error: checksumFailureText,
          ),
        );
        return;
      }
      _emit(ModelDownloadState(id, DownloadPhase.installing, progress: 1));
      await EdgeAiRuntime.ensureInitialized();
      if (entry.embedder) {
        await FlutterEdgeAi.installEmbedder().modelFromFile(path).install();
      } else {
        await FlutterEdgeAi.installModel(
          modelType: entry.modelType,
          fileType: entry.fileType,
        ).fromFile(path).install();
      }
      _ready.add(id);
      await (await SharedPreferences.getInstance()).setStringList(
        _readyKey,
        _ready.toList(),
      );
      _unbind(id);
      _emit(ModelDownloadState(id, DownloadPhase.ready, progress: 1));
      debugPrint('[models] $id verified and installed');
    } catch (e) {
      debugPrint('[models] $id install failed: $e');
      _emit(
        ModelDownloadState(
          id,
          DownloadPhase.failed,
          progress: 1,
          error: setupFailureText,
        ),
      );
    } finally {
      _finishing.remove(id);
    }
  }

  /// A download that finished while Saarthi's process was dead is complete on disk but was
  /// never checked or installed. Finds those at start and finishes them, whether or not the
  /// downloader still lists the transfer.
  Future<void> _recoverFinishedFiles() async {
    for (final entry in _entries.values.toList()) {
      final id = entry.variantId;
      if (_ready.contains(id) || _finishing.contains(id) || current(id).active)
        continue;
      try {
        final path = await pathFor(entry);
        final file = File(path);
        if (await file.exists() && await file.length() == entry.sizeBytes) {
          debugPrint(
            '[models] $id finished while Saarthi was closed; checking it now',
          );
          unawaited(_finishFile(entry, path));
        }
      } catch (e) {
        debugPrint('[models] recover $id: $e');
      }
    }
  }

  Future<void> _deleteFile(ModelEntry entry) async {
    try {
      final path = await _taskFor(entry, wifiOnly: false).filePath();
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (e) {
      debugPrint('[models] could not delete ${entry.installFilename}: $e');
    }
  }

  Future<void> _saveEntries() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _entriesKey,
      jsonEncode([for (final e in _entries.values) e.toJson()]),
    );
  }

  void _emit(ModelDownloadState state) {
    final before = _states[state.variantId];
    _states[state.variantId] = state;
    _changes.add(state);
    DownloadNotifier.instance.onModelState(
      before,
      state,
      _entries[state.variantId],
    );
  }

  Future<bool> _wifiOnly() async {
    final stats = await SaarthiCore.getDeviceStats();
    return stats.dataSaver ||
        ((await SharedPreferences.getInstance()).getBool(
              wifiOnlyDownloadsKey,
            ) ??
            false);
  }

  /// Re-applies the Wi-Fi-only choice to downloads in progress: pause, then resume the same
  /// task with the new constraint (partial data is kept). Best effort: verify on a device;
  /// if the downloader ignores it, the setting still applies to every new or retried download.
  Future<void> applyNetworkPolicy() async {
    await initialize();
    final wifiOnly = await _wifiOnly();
    for (final id in _bound.keys.toList()) {
      final phase = current(id).phase;
      if (phase != DownloadPhase.downloading &&
          phase != DownloadPhase.queued &&
          phase != DownloadPhase.waitingForNetwork)
        continue;
      final task = _downloader.transfers.forId(id)?.task;
      if (task is! DownloadTask || task.requiresWiFi == wifiOnly) continue;
      try {
        await _downloader.pause(task);
        await _downloader.resume(task.copyWith(requiresWiFi: wifiOnly));
        debugPrint('[models] $id now wifiOnly=$wifiOnly');
      } catch (e) {
        debugPrint('[models] could not re-apply network policy to $id: $e');
      }
    }
  }
}
