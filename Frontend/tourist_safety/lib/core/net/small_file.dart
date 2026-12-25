// lib/core/net/small_file.dart
//
// A small model the phone loads once and keeps: by the system's downloader, on Wi-Fi only when they want it so, and used only when it is
// the very file that was measured. Switched off, the file goes.
import 'dart:async';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'wifi_only.dart';

enum SmallPhase { off, absent, waiting, loading, ready, failed }

@immutable
class SmallState {
  const SmallState(this.phase, [this.progress = 0]);

  final SmallPhase phase;
  final double progress;
}

/// Which file is wanted, and how to know it.
typedef SmallSource = ({String version, String url, int bytes, String sha256, Map<String, String> headers});

class SmallFile {
  SmallFile({required this.folder, required this.offKey, required String group, required this.source, this.onReady})
    : _downloader = (() => FileDownloader.scoped(group));

  final String folder, offKey;

  /// Null when there is none for this phone.
  final Future<SmallSource?> Function() source;

  /// A file has just come. The older ones are gone.
  final void Function()? onReady;

  final FileDownloader Function() _downloader;
  late final FileDownloader _loads = _downloader();

  final ValueNotifier<SmallState> state = ValueNotifier(const SmallState(SmallPhase.absent));

  Future<void>? _started;
  Transfer? _transfer;
  SmallSource? _wanted;
  String? _have;

  /// It can be used. Also while a newer one is on its way.
  bool get ready => _have != null && state.value.phase != SmallPhase.off;

  /// The version that is on the phone.
  String? get version => _have;

  Future<Directory> _folder() async => Directory('${(await getApplicationSupportDirectory()).path}/$folder');

  /// A file of this version: the model itself, or something kept beside it.
  Future<File> file([String end = 'onnx', String? of]) async => File('${(await _folder()).path}/${of ?? _have ?? _wanted?.version}.$end');

  /// What there is already. Safe to call often.
  Future<void> known() => _started ??= () async {
    try {
      if ((await SharedPreferences.getInstance()).getBool(offKey) ?? false) {
        state.value = const SmallState(SmallPhase.off);
        return;
      }
      final dir = await _folder();
      if (!dir.existsSync()) return;
      final there = dir.listSync().whereType<File>().where((f) => f.path.endsWith('.onnx')).toList()
        ..sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
      if (there.isEmpty) return;
      _have = there.first.uri.pathSegments.last.replaceFirst('.onnx', '');
      state.value = const SmallState(SmallPhase.ready);
    } catch (e) {
      debugPrint('[$folder] $e');
    }
  }();

  /// It is needed: loads the file unless it is there, switched off or on its way. Never waited for. [newer]: also asks whether there is a
  /// newer one than the one here.
  Future<void> want({bool newer = false}) async {
    await known();
    if (state.value.phase case SmallPhase.off || SmallPhase.loading || SmallPhase.waiting) return;
    if (ready && !newer) return;
    try {
      final w = await source();
      if (w == null || w.version == _have || state.value.phase == SmallPhase.off) return;
      _wanted = w;
      final task = '$folder-${w.version}';
      state.value = const SmallState(SmallPhase.waiting);
      await _loads.start(autoCleanDatabase: true);
      if (await WifiOnly.read()) await WifiOnly.apply();
      final old = _loads.transfers.forId(task);
      if (old != null && !old.status.isNotFinalState) {
        if (old.status == TaskStatus.complete && (await file('part', w.version)).existsSync()) return await _check();
        _loads.transfers.remove(task);
      }
      _follow(
        await _loads.transfers.getOrStart(
          DownloadTask(
            taskId: task,
            url: w.url,
            headers: w.headers,
            filename: '${w.version}.part',
            directory: folder,
            baseDirectory: BaseDirectory.applicationSupport,
            updates: Updates.statusAndProgress,
            retries: 5,
            allowPause: true,
          ),
        ),
      );
    } catch (e) {
      debugPrint('[$folder] load: $e');
      _rest(SmallPhase.failed);
    }
  }

  /// Nothing is on its way any more: what is there counts, else [phase].
  void _rest(SmallPhase phase) => state.value = SmallState(_have != null ? SmallPhase.ready : phase);

  void _follow(Transfer t) {
    _transfer?.statusNotifier.removeListener(_moved);
    _transfer?.progressNotifier.removeListener(_moved);
    _transfer = t;
    t.statusNotifier.addListener(_moved);
    t.progressNotifier.addListener(_moved);
    _moved();
  }

  void _moved() {
    final t = _transfer;
    if (t == null || state.value.phase == SmallPhase.off || _have != null && _have == _wanted?.version) return;
    final done = (t.progressNotifier.value ?? 0).clamp(0.0, 1.0);
    switch (t.statusNotifier.value) {
      case TaskStatus.complete:
        unawaited(_check());
      case TaskStatus.failed || TaskStatus.notFound || TaskStatus.canceled:
        _rest(SmallPhase.failed);
      case TaskStatus.running when !WifiOnly.holds:
        state.value = SmallState(SmallPhase.loading, done);
      default:
        state.value = SmallState(SmallPhase.waiting, done);
    }
  }

  bool _checking = false;

  /// Only the very file that was measured is used.
  Future<void> _check() async {
    final w = _wanted;
    if (_checking || w == null) return;
    _checking = true;
    try {
      final part = await file('part', w.version);
      final whole = part.existsSync() && part.lengthSync() == w.bytes && '${await sha256.bind(part.openRead()).first}' == w.sha256;
      if (whole) await part.rename((await file('onnx', w.version)).path);
      if (!whole && part.existsSync()) await part.delete();
      _loads.transfers.remove('$folder-${w.version}');
      if (state.value.phase == SmallPhase.off) return;
      if (!whole) return _rest(SmallPhase.failed);
      _have = w.version;
      state.value = const SmallState(SmallPhase.ready);
      onReady?.call();
      for (final f in (await _folder()).listSync().whereType<File>()) {
        if (!f.uri.pathSegments.last.startsWith('${w.version}.')) await f.delete();
      }
    } catch (e) {
      debugPrint('[$folder] check: $e');
      _rest(SmallPhase.failed);
    } finally {
      _checking = false;
    }
  }

  /// Off: the file goes.
  Future<void> turn(bool on) async {
    await (await SharedPreferences.getInstance()).setBool(offKey, !on);
    if (on) {
      state.value = const SmallState(SmallPhase.absent);
      return want();
    }
    state.value = const SmallState(SmallPhase.off);
    await _transfer?.cancel();
    _have = null;
    final dir = await _folder();
    if (dir.existsSync()) await dir.delete(recursive: true);
  }
}
