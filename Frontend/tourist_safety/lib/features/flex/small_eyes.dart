// lib/features/flex/small_eyes.dart
//
// What a photo is of. A small model on the phone (TinyCLIP, 24 MB, MIT licence) turns a photo and a few plain words into numbers; the
// words a photo is close to say what it shows. Loaded once, the first time photos are looked at; without it the plain facts still choose.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:background_downloader/background_downloader.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/net/wifi_only.dart';
import 'media.dart';
import 'photo_facts.dart';
import 'small_words.dart';

enum EyesPhase { off, absent, waiting, loading, ready, failed }

@immutable
class EyesState {
  const EyesState(this.phase, [this.progress = 0]);

  final EyesPhase phase;
  final double progress;
}

class SmallEyes {
  SmallEyes._();
  static final instance = SmallEyes._();

  static const bytes = 24281512;
  static const _sha256 = '844d1a46ab18acf50c989e541b12fe3b6dc7f8d6004725b4e992d142788e0600';
  static const _url =
      'https://huggingface.co/onnx-community/TinyCLIP-ViT-8M-16-Text-3M-YFCC15M-ONNX/resolve/9463a9c508a344c837ffefe9d724f3827bf2dc79/onnx/model_int8.onnx';
  static const _size = 512;
  static const _folder = 'photo_eyes', _task = 'photo-eyes-1', _offKey = 'photo_eyes_off';

  final ValueNotifier<EyesState> state = ValueNotifier(const EyesState(EyesPhase.absent));
  late final FileDownloader _downloader = FileDownloader.scoped('saarthi_eyes');

  Future<void>? _started;
  Future<bool>? _opened;
  Timer? _tired;
  Transfer? _transfer;

  /// The vectors of the words of each kind, in the order of [Kind.values].
  List<List<Float32List>>? _words;

  bool get ready => state.value.phase == EyesPhase.ready;

  Future<File> _file([String end = 'onnx']) async => File('${(await getApplicationSupportDirectory()).path}/$_folder/1.$end');

  /// What there is already. Safe to call often.
  Future<void> known() => _started ??= () async {
    try {
      if ((await SharedPreferences.getInstance()).getBool(_offKey) ?? false) {
        state.value = const EyesState(EyesPhase.off);
      } else if ((await _file()).existsSync()) {
        state.value = const EyesState(EyesPhase.ready);
      }
    } catch (e) {
      debugPrint('[eyes] $e');
    }
  }();

  /// They are needed: loads the file unless it is there, switched off or on its way. Never waited for.
  Future<void> want() async {
    await known();
    if (state.value.phase case EyesPhase.off || EyesPhase.ready || EyesPhase.loading || EyesPhase.waiting) return;
    try {
      state.value = const EyesState(EyesPhase.waiting);
      await _downloader.start(autoCleanDatabase: true);
      if (await WifiOnly.read()) await WifiOnly.apply();
      final old = _downloader.transfers.forId(_task);
      if (old != null && !old.status.isNotFinalState) {
        if (old.status == TaskStatus.complete && (await _file('part')).existsSync()) return await _check();
        _downloader.transfers.remove(_task);
      }
      _follow(
        await _downloader.transfers.getOrStart(
          DownloadTask(
            taskId: _task,
            url: _url,
            filename: '1.part',
            directory: _folder,
            baseDirectory: BaseDirectory.applicationSupport,
            updates: Updates.statusAndProgress,
            retries: 5,
            allowPause: true,
          ),
        ),
      );
    } catch (e) {
      debugPrint('[eyes] load: $e');
      state.value = const EyesState(EyesPhase.failed);
    }
  }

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
    if (t == null || state.value.phase == EyesPhase.off || ready) return;
    final done = (t.progressNotifier.value ?? 0).clamp(0.0, 1.0);
    switch (t.statusNotifier.value) {
      case TaskStatus.complete:
        unawaited(_check());
      case TaskStatus.failed || TaskStatus.notFound || TaskStatus.canceled:
        state.value = const EyesState(EyesPhase.failed);
      case TaskStatus.running when !WifiOnly.holds:
        state.value = EyesState(EyesPhase.loading, done);
      default:
        state.value = EyesState(EyesPhase.waiting, done);
    }
  }

  bool _checking = false;

  /// Only the very file that was measured is used.
  Future<void> _check() async {
    if (_checking) return;
    _checking = true;
    try {
      final part = await _file('part');
      final whole = part.existsSync() && part.lengthSync() == bytes && '${await sha256.bind(part.openRead()).first}' == _sha256;
      if (whole) await part.rename((await _file()).path);
      if (!whole && part.existsSync()) await part.delete();
      _downloader.transfers.remove(_task);
      if (state.value.phase != EyesPhase.off) state.value = EyesState(whole ? EyesPhase.ready : EyesPhase.failed);
      // Its words are read now, not when somebody waits for a picture.
      if (ready) unawaited(open());
    } catch (e) {
      debugPrint('[eyes] check: $e');
      state.value = const EyesState(EyesPhase.failed);
    } finally {
      _checking = false;
    }
  }

  /// Off: the file goes, and photos are chosen by the plain facts.
  Future<void> turn(bool on) async {
    await (await SharedPreferences.getInstance()).setBool(_offKey, !on);
    if (on) {
      state.value = const EyesState(EyesPhase.absent);
      return want();
    }
    state.value = const EyesState(EyesPhase.off);
    await _transfer?.cancel();
    await _rest();
    final folder = (await _file()).parent;
    if (folder.existsSync()) await folder.delete(recursive: true);
  }

  // Looking ---------------------------------------------------------------------------------------------------------------------------

  /// Opened for as long as photos are looked at. False while there is no file, or where the phone cannot run it.
  Future<bool> open() async {
    await known();
    if (!ready) return false;
    stay();
    return _opened ??= () async {
      try {
        if (!await Media.eyesOpen((await _file()).path)) return false;
        _words ??= await _read();
        return true;
      } catch (e) {
        debugPrint('[eyes] open: $e');
        return false;
      }
    }();
  }

  /// Still in use. Two minutes after the last photo its memory is given back.
  void stay() {
    _tired?.cancel();
    _tired = Timer(const Duration(minutes: 2), () => unawaited(_rest()));
  }

  Future<void> _rest() async {
    _tired?.cancel();
    if (_opened == null) return;
    _opened = null;
    await Media.eyesClose();
  }

  /// The words are turned into numbers once, by the same model, and kept beside it.
  Future<List<List<Float32List>>> _read() async {
    final kept = await _file('words$smallMark');
    if (kept.existsSync() && kept.lengthSync() == smallWords.values.fold(0, (n, w) => n + w.length) * _size * 4) {
      final all = (await kept.readAsBytes()).buffer.asFloat32List();
      var i = 0;
      return [
        for (final k in Kind.values) [for (final _ in smallWords[k]!) Float32List.sublistView(all, i, i += _size)],
      ];
    }
    final out = [
      for (final k in Kind.values) [for (final ids in smallWords[k]!) await Media.eyesRead(ids)],
    ];
    final all = BytesBuilder(copy: false);
    for (final v in out.expand((k) => k)) {
      all.add(v.buffer.asUint8List(v.offsetInBytes, v.lengthInBytes));
    }
    await kept.writeAsBytes(all.takeBytes(), flush: true);
    return out;
  }

  /// How sure it is of every kind; together they are 1. Empty before [open].
  Map<Kind, double> kinds(Float32List photo) => _words == null ? const {} : kindsOf(photo, _words!);
}

/// The nearest words of a kind speak for it.
Map<Kind, double> kindsOf(Float32List photo, List<List<Float32List>> words) {
  final near = [for (final k in Kind.values) words[k.index].map((w) => _dot(photo, w)).reduce(math.max) * smallSteep + smallStarts[k]!];
  final top = near.reduce(math.max), all = near.fold(0.0, (s, n) => s + math.exp(n - top));
  return {for (final k in Kind.values) k: math.exp(near[k.index] - top) / all};
}

double _dot(Float32List a, Float32List b) {
  var s = 0.0;
  for (var i = 0; i < a.length; i++) {
    s += a[i] * b[i];
  }
  return s;
}
