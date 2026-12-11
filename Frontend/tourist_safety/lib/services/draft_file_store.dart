// lib/services/draft_file_store.dart
//
// image_picker returns files inside the OS *cache* directory, which Android/iOS may purge at any
// time (and the iOS app-container path itself can change between launches/updates). Registration
// takes minutes and spans several screens, so every picked file is copied here immediately.
//
// pubspec:  flutter pub add path_provider      (path is already a dependency via sqflite)

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

abstract final class DraftFileStore {
  static Future<Directory> _dir() async {
    final base = await getApplicationSupportDirectory(); // app-private, not user-visible, not cache
    final dir = Directory(p.join(base.path, 'registration_drafts'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// Copies [sourcePath] into persistent app storage and returns the copy.
  static Future<File> persist(String sourcePath, {String prefix = 'file'}) async {
    final dir = await _dir();
    final ext = p.extension(sourcePath);
    final name = '${prefix}_${DateTime.now().microsecondsSinceEpoch}${ext.isEmpty ? '.jpg' : ext}';
    return File(sourcePath).copy(p.join(dir.path, name));
  }

  /// Finds a previously persisted file. Tries the stored path first, then the same file name
  /// inside the current drafts folder (iOS changes the container path between launches).
  static Future<File?> resolve(String? storedPath) async {
    if (storedPath == null || storedPath.isEmpty) return null;
    final direct = File(storedPath);
    if (await direct.exists()) return direct;
    final dir = await _dir();
    final byName = File(p.join(dir.path, p.basename(storedPath)));
    return await byName.exists() ? byName : null;
  }

  static Future<void> deleteOne(String? path) async {
    if (path == null || path.isEmpty) return;
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// Removes every draft copy (call after registration finishes: do not leave medical records
  /// lying around on the device).
  static Future<void> clearAll() async {
    try {
      final dir = await _dir();
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
  }
}
