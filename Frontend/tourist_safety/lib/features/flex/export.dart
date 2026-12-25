// lib/features/flex/export.dart
//
// A scene becomes a file. It is painted anew from pixels, so nothing the photos carried (place, camera, time) can be in it, and its
// name says nothing either.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'book/pdf.dart';
import 'media.dart';
import 'photo_facts.dart';
import 'scene.dart';

/// It was stopped by the person.
class Stopped implements Exception {
  const Stopped();
}

/// There is no room on the phone for it.
class NoRoom implements Exception {
  const NoRoom();
}

abstract final class FlexExport {
  static const jpegMime = 'image/jpeg', filmMime = 'video/mp4', pdfMime = 'application/pdf';

  /// A new empty place for a file; what was made earlier than yesterday is cleared away.
  static Future<String> _path(String what, String ending) async {
    final dir = Directory(p.join((await getTemporaryDirectory()).path, 'flex'));
    await dir.create(recursive: true);
    final old = DateTime.now().subtract(const Duration(days: 1));
    await for (final f in dir.list()) {
      if (f is File && (await f.lastModified()).isBefore(old)) await f.delete();
    }
    return p.join(dir.path, 'saarthi_${what}_${math.Random().nextInt(900000) + 100000}.$ending');
  }

  /// How large a photo has to be read for the place it stands in.
  static int _side(PhotoLayer l, PhotoFacts f, double scale) {
    final w = l.box.width, h = l.box.height, shape = f.shape;
    final longer = shape > w / h ? h * math.max(shape, 1) : w / math.min(shape, 1);
    return (longer * 1.06 * scale).ceil().clamp(64, 3200);
  }

  static Future<ui.Image?> _read(PhotoFacts f, int side) async {
    final bytes = await Media.picture(f.uri, side: side, film: f.film, at: f.length ~/ 3);
    if (bytes == null) return null;
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }

  static Future<Uint8List> _pixels(Scene s, SceneAssets a, double t, double scale, [Rect? part]) async {
    final recorder = ui.PictureRecorder(), r = part ?? s.shape.whole;
    final c = Canvas(recorder)
      ..scale(scale)
      ..translate(-r.left, -r.top);
    paintScene(c, s, a, t: t);
    final picture = recorder.endRecording();
    final image = await picture.toImage((r.width * scale).round(), (r.height * scale).round());
    picture.dispose();
    try {
      return (await image.toByteData())!.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  /// The pages of a book as a PDF. A page is asked for when it is its turn. [onPage] hears how many are done.
  static Future<String> book(
    List<(Scene, Map<String, PhotoFacts>) Function()> pages, {
    void Function(int done)? onPage,
    bool Function()? stop,
  }) async {
    if (await Media.room() < 40 * 1000 * 1000) throw const NoRoom();
    final path = await _path('book', 'pdf'), pdf = await PagesPdf.open(path), awake = _Awake();
    var done = false;
    try {
      for (final (i, page) in pages.indexed) {
        if (stop?.call() ?? false) throw const Stopped();
        await awake.here;
        final (s, photos) = page();
        // About 200 dots to the inch on A4.
        const scale = 1.5;
        final file = File(await picture(s, photos, scale: scale, quality: 88));
        await pdf.add(await file.readAsBytes(), (s.shape.width * scale).round(), (s.shape.height * scale).round());
        await file.delete();
        onPage?.call(i + 1);
      }
      await pdf.close();
      done = true;
      return path;
    } finally {
      awake.close();
      if (!done) {
        try {
          await pdf.drop();
          await File(path).delete();
        } catch (_) {
          // It is cleared away tomorrow.
        }
      }
    }
  }

  /// The picture of a scene at its full size, as a JPEG.
  /// Only [part] of it when that is given.
  static Future<String> picture(Scene s, Map<String, PhotoFacts> photos, {double scale = 1, int quality = 93, Rect? part}) async {
    final r = part ?? s.shape.whole, images = <String, ui.Image>{};
    try {
      final wanted = <String, int>{};
      for (final l in s.layers) {
        for (final (p, _) in l.photos) {
          if (photos[p.image] case final f?) wanted[p.image] = math.max(wanted[p.image] ?? 0, _side(p, f, scale));
        }
      }
      for (final MapEntry(key: name, value: side) in wanted.entries) {
        if (await _read(photos[name]!, side) case final i?) images[name] = i;
      }
      final path = await _path(s.shape.name, 'jpg');
      await Media.jpeg(
        await _pixels(s, SceneAssets(images), s.rest, scale, part),
        (r.width * scale).round(),
        (r.height * scale).round(),
        path,
        quality: quality,
      );
      return path;
    } finally {
      for (final i in images.values) {
        i.dispose();
      }
    }
  }

  /// A piece of a song for a film of [seconds].
  static Future<String> sound(String song, double from, double seconds) async {
    final to = await _path('sound', 'm4a');
    await Media.cut(song, from: from, seconds: seconds, to: to);
    return to;
  }

  static const _fps = 30, _spedKey = 'flex.ms_a_frame';

  /// How long this phone will need for a film, from its own earlier ones. Null before the first.
  static Future<Duration?> takes(Scene s) async {
    final ms = (await SharedPreferences.getInstance()).getDouble(_spedKey);
    return ms == null ? null : Duration(milliseconds: (ms * s.seconds * _fps).round());
  }

  /// The film of a scene as an MP4 (H.264). [onPart] hears from 0 to 1; [stop] is asked before every frame.
  static Future<String> film(
    Scene s,
    Map<String, PhotoFacts> photos, {
    String? music,
    void Function(double part)? onPart,
    bool Function()? stop,
  }) async {
    // When each photo is needed, and how large. Only those on the screen are held: twenty large photos would not fit into the memory.
    final needs = <String, ({double from, double until, int side})>{};
    // A slow phone gets a film of 720 lines: still sharper than what Instagram keeps of it.
    final prefs = await SharedPreferences.getInstance(), known = prefs.getDouble(_spedKey) ?? 90.0;
    final scale = known * s.seconds * _fps > 100000 ? 2 / 3 : 1.0;
    for (final l in s.layers) {
      for (final (p, _) in l.photos) {
        final f = photos[p.image];
        if (f == null) continue;
        final from = math.max(l.from, p.from),
            until = math.min(l.until, p.until),
            had = needs[p.image],
            side = _side(p, f, scale * (p.drift == null ? 1 : 1.05));
        needs[p.image] = (from: math.min(from, had?.from ?? from), until: math.max(until, had?.until ?? until), side: math.max(side, had?.side ?? 0));
      }
    }
    final w = (s.shape.width * scale / 2).round() * 2, h = (s.shape.height * scale / 2).round() * 2;
    // The file itself is about twenty; Android wants some air as well.
    if (await Media.room() < 120 * 1000 * 1000) throw const NoRoom();
    final path = await _path('film', 'mp4'), images = <String, ui.Image>{}, frames = (s.seconds * _fps).round();
    final awake = _Awake();
    var running = false;
    try {
      await Media.filmStart(path: path, width: w, height: h, fps: _fps, bitrate: scale == 1 ? 12000000 : 6500000, music: music);
      running = true;
      final clock = Stopwatch()..start();
      for (var i = 0; i < frames; i++) {
        if (stop?.call() ?? false) throw const Stopped();
        await awake.here;
        final t = i / _fps;
        for (final MapEntry(key: name, value: n) in needs.entries) {
          if (images.containsKey(name)) {
            if (t > n.until + 0.2) images.remove(name)!.dispose();
          } else if (t >= n.from - 0.05 && t < n.until) {
            if (await _read(photos[name]!, n.side) case final image?) images[name] = image;
          }
        }
        await Media.filmFrame(await _pixels(s, SceneAssets(images), t, scale));
        onPart?.call((i + 1) / frames);
      }
      await Media.filmFinish();
      running = false;
      // At the size of a story, whichever size it was made in.
      final ms = clock.elapsedMilliseconds / frames / (scale * scale);
      await prefs.setDouble(_spedKey, ms * 0.6 + known * 0.4);
      return path;
    } on PlatformException catch (e) {
      if ('${e.message}'.contains(RegExp('ENOSPC|No space', caseSensitive: false))) throw const NoRoom();
      rethrow;
    } finally {
      awake.close();
      if (running) {
        await Media.filmCancel();
        try {
          await File(path).delete();
        } catch (_) {
          // It was never written.
        }
      }
      for (final i in images.values) {
        i.dispose();
      }
    }
  }
}

/// Android stops drawing for an app that is not in sight: the film waits and goes on when they are back.
class _Awake with WidgetsBindingObserver {
  _Awake() {
    WidgetsBinding.instance.addObserver(this);
    unawaited(Media.stayOn(true));
  }

  Completer<void>? _away;

  Future<void> get here async => _away?.future;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _away?.complete();
      _away = null;
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _away ??= Completer<void>();
    }
  }

  void close() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(Media.stayOn(false));
  }
}
