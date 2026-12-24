// lib/features/update/update_download.dart
//
// The app update's download, run by the system downloader (a foreground service on Android) rather than by a
// screen: it keeps going when the update page is closed, the app is sent to the background or swiped away, and
// continues where it stopped after a dropped connection. Progress and "ready to install" are notifications; the
// finished file is checked against the server's SHA-256 before anything offers to install it.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/net/wifi_only.dart';
import 'update_models.dart';

enum UpdatePhase { idle, downloading, waiting, paused, verifying, ready, failed }

/// Where the update's download stands, for the build in [build].
@immutable
class UpdateDownloadState {
  const UpdateDownloadState(this.phase, {this.build = 0, this.progress = 0, this.error, this.file});

  static const idle = UpdateDownloadState(UpdatePhase.idle);

  final UpdatePhase phase;
  final int build;

  /// 0 to 1.
  final double progress;

  /// Why it failed, in words for the user.
  final String? error;

  /// The verified APK, once [phase] is [UpdatePhase.ready].
  final File? file;

  /// Running, waiting for a network, or checking the file: nothing for the user to do.
  bool get busy => phase == UpdatePhase.downloading || phase == UpdatePhase.waiting || phase == UpdatePhase.verifying;
}

/// What is being downloaded: enough to check the file after an app restart.
class _Wanted {
  const _Wanted({required this.build, required this.name, required this.size, required this.sha256, this.must = false});

  factory _Wanted.of(UpdateOffer o) => _Wanted(build: o.build, name: o.name, size: o.size, sha256: o.sha256, must: o.required);

  static _Wanted? tryParse(String? raw) {
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      return _Wanted(build: j['build'] as int, name: j['name'] as String, size: j['size'] as int, sha256: j['sha256'] as String, must: j['must'] == true);
    } catch (_) {
      return null;
    }
  }

  final int build;
  final String name;
  final int size;
  final String sha256;

  /// Saarthi does not go on without it: it never waits for Wi-Fi.
  final bool must;

  String get taskId => 'update-$build';
  String get filename => 'update-$build.apk';
  String encode() => jsonEncode({'build': build, 'name': name, 'size': size, 'sha256': sha256, 'must': must});
}

class UpdateDownload {
  UpdateDownload._();

  static final instance = UpdateDownload._();

  static const _directory = 'updates';
  static const _wantedKey = 'update.download_v1';

  final FileDownloader _downloader = FileDownloader.scoped('saarthi_update');

  /// The download's state; the update page and sheet draw from it.
  final ValueNotifier<UpdateDownloadState> state = ValueNotifier(UpdateDownloadState.idle);

  /// Called when the user taps one of the download's notifications (the app routes to the update page).
  VoidCallback? onNotificationTap;

  _Wanted? _wanted;
  VoidCallback? _unbind;
  Future<void>? _started;
  bool _verifying = false;

  /// Picks up a download from an earlier run (still going, or finished while the app was closed). Safe to call
  /// more than once.
  Future<void> initialize() => _started ??= _initialize().catchError((Object e) {
        _started = null;
        throw e;
      });

  Future<void> _initialize() async {
    final prefs = await SharedPreferences.getInstance();
    _wanted = _Wanted.tryParse(prefs.getString(_wantedKey));
    await WifiOnly.read();
    // A foreground service: no time limit, and not stopped when the app is swiped away.
    await _downloader.configure(globalConfig: [(Config.runInForeground, true)]);
    await _downloader.start(autoCleanDatabase: true);
    final wanted = _wanted;
    if (wanted == null) return;
    final transfer = _downloader.transfers.forId(wanted.taskId);
    if (transfer != null) {
      _bind(transfer, wanted);
    } else if (await _fileOf(wanted).then((f) => f.existsSync())) {
      unawaited(_verify(wanted)); // it finished while the app was closed
    }
    debugPrint('[update] download picked up for build ${wanted.build}: ${state.value.phase.name}');
  }

  /// The state for [build]: idle when the download in hand is for another build.
  UpdateDownloadState stateFor(int build) => state.value.build == build ? state.value : UpdateDownloadState.idle;

  /// Starts (or continues) downloading [offer] from [url]. Returns at once; follow [state].
  Future<void> start(UpdateOffer offer, Uri url) async {
    await initialize();
    final wanted = _Wanted.of(offer);
    final now = stateFor(offer.build);
    if (now.busy || now.phase == UpdatePhase.ready) return;
    if (now.phase == UpdatePhase.paused) {
      await resume();
      return;
    }
    // Only the newest build is kept: an older one's download stops and its file goes.
    final old = _wanted;
    if (old != null && old.build != wanted.build) await _drop(old);
    _wanted = wanted;
    await (await SharedPreferences.getInstance()).setString(_wantedKey, wanted.encode());

    if (await _fileOf(wanted).then((f) => f.existsSync())) {
      await _verify(wanted); // downloaded before: checked, not fetched again
      if (state.value.phase == UpdatePhase.ready) return;
    }
    if (await WifiOnly.read()) await WifiOnly.apply(free: wanted.must);
    _set(UpdateDownloadState(UpdatePhase.downloading, build: wanted.build));
    final existing = _downloader.transfers.forId(wanted.taskId);
    if (existing != null && !existing.status.isNotFinalState) {
      _unbindNow();
      _downloader.transfers.remove(wanted.taskId);
    }
    final transfer = await _downloader.transfers.getOrStart(_task(wanted, url));
    _bind(transfer, wanted);
    debugPrint('[update] download started for build ${wanted.build} (${wanted.size} B)');
  }

  Future<void> pause() async {
    final wanted = _wanted;
    if (wanted == null) return;
    await _downloader.transfers.forId(wanted.taskId)?.pause();
  }

  /// Continues a paused download; one that cannot continue reports failed, and Try again starts it over.
  Future<void> resume() async {
    final wanted = _wanted;
    if (wanted == null) return;
    final transfer = _downloader.transfers.forId(wanted.taskId);
    if (transfer == null || !await transfer.resume()) {
      _set(UpdateDownloadState(UpdatePhase.failed, build: wanted.build, error: 'The download could not continue. Tap Try again.'));
    }
  }

  /// Deletes downloaded updates no newer than [upToBuild] (installed or superseded), and forgets them.
  Future<void> clean({required int upToBuild}) async {
    await initialize();
    final wanted = _wanted;
    if (wanted != null && wanted.build <= upToBuild) await _drop(wanted);
    final dir = Directory('${(await getApplicationSupportDirectory()).path}/$_directory');
    if (!dir.existsSync()) return;
    for (final f in dir.listSync()) {
      final m = RegExp(r'update-(\d+)\.apk$').firstMatch(f.path);
      if (f is File && m != null && int.parse(m.group(1)!) <= upToBuild) f.deleteSync();
    }
  }

  // ------------------------------------------------------------------ inside

  DownloadTask _task(_Wanted w, Uri url) => DownloadTask(
        taskId: w.taskId,
        url: url.toString(),
        filename: w.filename,
        headers: {if (url.host.contains('ngrok')) 'ngrok-skip-browser-warning': 'true'},
        directory: _directory,
        baseDirectory: BaseDirectory.applicationSupport,
        updates: Updates.statusAndProgress,
        retries: 10,
        allowPause: true,
        priority: 0,
        displayName: 'Saarthi ${w.name}',
        transferHints: const {TransferHint.userInitiated, TransferHint.largeFile},
        stallTimeout: const Duration(seconds: 30),
        notificationConfig: TaskNotificationConfig(
          running: TaskNotification('Downloading Saarthi ${w.name}', '{progress} · {timeRemaining} left'),
          complete: TaskNotification('Saarthi ${w.name} is ready', 'Tap to install the update'),
          paused: TaskNotification('Saarthi update paused', 'Open Saarthi to continue'),
          error: TaskNotification('Saarthi update did not download', 'Open Saarthi to try again'),
          progressBar: true,
          tapOpensFile: false,
        ),
      );

  Future<File> _fileOf(_Wanted w) async => File('${(await getApplicationSupportDirectory()).path}/$_directory/${w.filename}');

  void _set(UpdateDownloadState s) => state.value = s;

  void _bind(Transfer transfer, _Wanted wanted) {
    _unbindNow();
    void update() {
      if (_verifying || state.value.phase == UpdatePhase.ready) return;
      final progress = (transfer.progressNotifier.value ?? 0).clamp(0.0, 1.0);
      final held = transfer.holdReasonNotifier.value != TransferHoldReason.none || (WifiOnly.holds && !wanted.must);
      switch (transfer.statusNotifier.value) {
        case TaskStatus.complete:
          unawaited(_verify(wanted));
        case TaskStatus.paused:
          _set(UpdateDownloadState(UpdatePhase.paused, build: wanted.build, progress: progress));
        case TaskStatus.failed || TaskStatus.notFound || TaskStatus.canceled:
          final code = switch (transfer.exceptionNotifier.value) {
            TaskHttpException(:final httpResponseCode) => httpResponseCode,
            _ => null,
          };
          _set(UpdateDownloadState(
            UpdatePhase.failed,
            build: wanted.build,
            progress: progress,
            error: switch (code) {
              401 || 403 || 404 || 410 => 'This download link has expired. Tap Try again for a fresh one.',
              _ => 'The download did not finish. Check your connection and tap Try again: it continues where it stopped.',
            },
          ));
        case TaskStatus.enqueued || TaskStatus.waitingToRetry:
          _set(UpdateDownloadState(held || progress > 0 ? UpdatePhase.waiting : UpdatePhase.downloading,
              build: wanted.build, progress: progress));
        case TaskStatus.running:
          _set(UpdateDownloadState(held ? UpdatePhase.waiting : UpdatePhase.downloading, build: wanted.build, progress: progress));
      }
    }

    void tapped() {
      if (transfer.notificationTapNotifier.value != null) onNotificationTap?.call();
    }

    final listen = Listenable.merge([
      transfer.statusNotifier,
      transfer.progressNotifier,
      transfer.holdReasonNotifier,
      transfer.exceptionNotifier,
    ]);
    listen.addListener(update);
    transfer.notificationTapNotifier.addListener(tapped);
    _unbind = () {
      listen.removeListener(update);
      transfer.notificationTapNotifier.removeListener(tapped);
    };
    update();
  }

  void _unbindNow() {
    _unbind?.call();
    _unbind = null;
  }

  /// Checks the finished file against the size and SHA-256 the server announced; a bad file is deleted.
  Future<void> _verify(_Wanted wanted) async {
    if (_verifying) return;
    _verifying = true;
    try {
      _set(UpdateDownloadState(UpdatePhase.verifying, build: wanted.build, progress: 1));
      final file = await _fileOf(wanted);
      final ok = file.existsSync() &&
          file.lengthSync() == wanted.size &&
          (await sha256.bind(file.openRead()).first).toString() == wanted.sha256;
      if (!ok) {
        debugPrint('[update] build ${wanted.build} failed its check; deleted');
        if (file.existsSync()) file.deleteSync();
        _unbindNow();
        _downloader.transfers.remove(wanted.taskId);
        _set(UpdateDownloadState(UpdatePhase.failed, build: wanted.build, error: 'The download was damaged. Tap Try again.'));
        return;
      }
      _unbindNow();
      _set(UpdateDownloadState(UpdatePhase.ready, build: wanted.build, progress: 1, file: file));
      debugPrint('[update] build ${wanted.build} downloaded and verified');
    } catch (e) {
      debugPrint('[update] check failed: $e');
      _set(UpdateDownloadState(UpdatePhase.failed, build: wanted.build, error: 'The download could not be checked. Tap Try again.'));
    } finally {
      _verifying = false;
    }
  }

  Future<void> _drop(_Wanted w) async {
    final transfer = _downloader.transfers.forId(w.taskId);
    if (transfer != null && transfer.status.isNotFinalState) await transfer.cancel();
    _unbindNow();
    _downloader.transfers.remove(w.taskId);
    final file = await _fileOf(w);
    if (file.existsSync()) file.deleteSync();
    if (_wanted?.build == w.build) {
      _wanted = null;
      await (await SharedPreferences.getInstance()).remove(_wantedKey);
    }
    if (state.value.build == w.build) _set(UpdateDownloadState.idle);
    if (w.must && await WifiOnly.read()) await WifiOnly.apply(); // it was let through; the rule holds for all again
  }
}
