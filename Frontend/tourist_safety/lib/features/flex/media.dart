// lib/features/flex/media.dart
//
// The phone's side of pictures: the photos of some days, what a file says about itself, and the way out into a file, the gallery or
// another app (packages/saarthi_core, media/).
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// What the phone lets us see: every photo, those somebody chose, or none. [place]: also where a photo was taken.
typedef PhotoAccess = ({bool all, bool some, bool place});

abstract final class Media {
  static const channel = MethodChannel('saarthi_core/media');

  static Future<PhotoAccess> access() async {
    try {
      final got = await channel.invokeMapMethod<String, Object?>('access') ?? const {};
      return (all: got['photos'] == 'all', some: got['photos'] == 'some', place: got['place'] == true);
    } catch (e) {
      debugPrint('[media] access: $e');
      return (all: false, some: false, place: false);
    }
  }

  /// Photos and videos taken between two moments, the newest first.
  static Future<List<Map<String, Object?>>> list(DateTime from, DateTime until, {int limit = 800}) async {
    final got = await channel.invokeListMethod<Map<Object?, Object?>>('list', {
      'from': from.millisecondsSinceEpoch,
      'until': until.millisecondsSinceEpoch,
      'limit': limit,
    });
    return [for (final m in got ?? const <Map<Object?, Object?>>[]) m.cast<String, Object?>()];
  }

  static Future<Map<String, Object?>> facts(String uri, {bool film = false}) async =>
      await channel.invokeMapMethod<String, Object?>('facts', {'uri': uri, 'film': film}) ?? const {};

  /// Upright, at most [side] on its longer side, without anything the file carried. Of a video the moment [at].
  static Future<Uint8List?> picture(String uri, {required int side, bool film = false, Duration at = Duration.zero}) =>
      channel.invokeMethod<Uint8List>('picture', {'uri': uri, 'side': side, 'film': film, 'at': at.inMilliseconds});

  /// What the phone's own small models and a few measures see on it. Null when the file cannot be opened.
  static Future<Map<String, Object?>?> look(String uri, {bool film = false, Duration at = Duration.zero}) =>
      channel.invokeMapMethod<String, Object?>('look', {'uri': uri, 'film': film, 'at': at.inMilliseconds});

  /// Opens the small model for what a photo is of: from then on [look] also gives "like", its 512 numbers. False where it cannot run.
  static Future<bool> eyesOpen(String path) async => await channel.invokeMethod<bool>('eyes.open', {'path': path}) ?? false;

  /// Words in the same numbers; [ids] is how the model writes them.
  static Future<Float32List> eyesRead(List<int> ids) async =>
      (await channel.invokeMethod<Float32List>('eyes.read', {'ids': Int64List.fromList(ids)}))!;
  static Future<void> eyesClose() => channel.invokeMethod<void>('eyes.close');

  static Future<void> jpeg(Uint8List pixels, int width, int height, String path, {int quality = 93}) =>
      channel.invokeMethod<void>('jpeg', {'pixels': pixels, 'width': width, 'height': height, 'path': path, 'quality': quality});

  /// Into the gallery, a PDF into Downloads. False where Android wants a permission for it: there the share sheet saves.
  static Future<bool> keep(String path, String name, String mime) async =>
      await channel.invokeMethod<bool>('keep', {'path': path, 'name': name, 'mime': mime}) ?? false;

  /// Opens Android's print window with a PDF. False where the phone cannot print.
  static Future<bool> print(String path, String name, int pages) async =>
      await channel.invokeMethod<bool>('print', {'path': path, 'name': name, 'pages': pages}) ?? false;

  static Future<Set<String>> there(List<String> apps) async {
    try {
      return {
        ...await channel.invokeListMethod<String>('there', {'apps': apps}) ?? const [],
      };
    } catch (e) {
      debugPrint('[media] apps: $e');
      return const {};
    }
  }

  static Future<bool> send(String app, List<String> paths, String mime) async {
    try {
      return await channel.invokeMethod<bool>('send', {'app': app, 'paths': paths, 'mime': mime}) ?? false;
    } catch (e) {
      debugPrint('[media] send: $e');
      return false;
    }
  }

  /// Free storage in bytes.
  static Future<int> room() async => await channel.invokeMethod<int>('room') ?? 0;

  /// Keeps the screen on while a film is made.
  static Future<void> stayOn(bool on) => channel.invokeMethod<void>('awake', on).catchError((Object e) => debugPrint('[media] awake: $e'));

  /// How a song sounds over time: {seconds, low, mid, high}, a hundred values a second each. At most its first seven minutes.
  static Future<Map<String, Object?>> hear(String path) async =>
      await channel.invokeMapMethod<String, Object?>('song.hear', {'path': path}) ?? const {};

  /// A piece of a song as a file of its own ([to], .m4a), fading out at its end.
  static Future<void> cut(String path, {required double from, required double seconds, required String to}) =>
      channel.invokeMethod<void>('song.cut', {'path': path, 'from': from, 'seconds': seconds, 'to': to});

  static Future<void> filmStart({
    required String path,
    required int width,
    required int height,
    required int fps,
    required int bitrate,
    String? music,
  }) => channel.invokeMethod<void>('film.start', {'path': path, 'width': width, 'height': height, 'fps': fps, 'bitrate': bitrate, 'music': ?music});

  static Future<void> filmFrame(Uint8List pixels) => channel.invokeMethod<void>('film.frame', pixels);
  static Future<void> filmFinish() => channel.invokeMethod<void>('film.finish');
  static Future<void> filmCancel() => channel.invokeMethod<void>('film.cancel');
}
