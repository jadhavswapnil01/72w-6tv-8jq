// lib/features/flex/small_eyes.dart
//
// What a photo is of. A small model on the phone (TinyCLIP, 24 MB, MIT licence) turns a photo and a few plain words into numbers; the
// words a photo is close to say what it shows. Loaded once, the first time photos are looked at; without it the plain facts still choose.
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../../core/net/small_file.dart';
import 'media.dart';
import 'photo_facts.dart';
import 'small_words.dart';

class SmallEyes {
  SmallEyes._();
  static final instance = SmallEyes._();

  static const bytes = 24281512;
  static const _size = 512;

  /// Its words are read when it comes, not when somebody waits for a picture.
  late final SmallFile file = SmallFile(
    folder: 'photo_eyes',
    offKey: 'photo_eyes_off',
    group: 'saarthi_eyes',
    source: () async => (
      version: '1',
      url:
          'https://huggingface.co/onnx-community/TinyCLIP-ViT-8M-16-Text-3M-YFCC15M-ONNX/resolve/9463a9c508a344c837ffefe9d724f3827bf2dc79/onnx/model_int8.onnx',
      bytes: bytes,
      sha256: '844d1a46ab18acf50c989e541b12fe3b6dc7f8d6004725b4e992d142788e0600',
      headers: const <String, String>{},
    ),
    onReady: () => unawaited(open()),
  );

  Future<bool>? _opened;
  Timer? _tired;

  /// The vectors of the words of each kind, in the order of [Kind.values].
  List<List<Float32List>>? _words;

  /// They are needed. Never waited for.
  Future<void> want() => file.want();

  /// Off: the file goes, and photos are chosen by the plain facts.
  Future<void> turn(bool on) async {
    if (!on) await _rest();
    await file.turn(on);
  }

  // Looking ---------------------------------------------------------------------------------------------------------------------------

  /// Opened for as long as photos are looked at. False while there is no file, or where the phone cannot run it.
  Future<bool> open() async {
    await file.known();
    if (!file.ready) return false;
    stay();
    return _opened ??= () async {
      try {
        if (!await Media.eyesOpen((await file.file()).path)) return false;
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
    final kept = await file.file('words$smallMark');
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
