import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

/// The app's own folders (Android: files, app_flutter, cache, databases).
class StorageLocations {
  const StorageLocations({
    required this.support,
    required this.documents,
    required this.temp,
    required this.databases,
  });

  final Directory support;
  final Directory documents;
  final Directory temp;
  final Directory databases;

  static Future<StorageLocations> current() async => StorageLocations(
    support: await getApplicationSupportDirectory(),
    documents: await getApplicationDocumentsDirectory(),
    temp: await getTemporaryDirectory(),
    databases: Directory(await getDatabasesPath()),
  );
}

class StoragePart {
  const StoragePart(this.id, this.label, this.bytes);

  final String id;
  final String label;
  final int bytes;
}

class StorageReport {
  const StorageReport(this.parts);

  final List<StoragePart> parts;

  int get total => parts.fold(0, (sum, c) => sum + c.bytes);
}

/// The assistant engine keeps its working cache here; deleting it under a loaded model breaks it.
const _engineCache = 'flutter_edge_ai';

/// What the app keeps on the phone, by what it is for.
Future<StorageReport> measureStorage(StorageLocations at) async {
  var speedUp = 0;
  if (await at.support.exists()) {
    await for (final e in at.support.list(followLinks: false)) {
      if (e is File && e.path.endsWith('.xnnpack_cache'))
        speedUp += await e.length();
    }
  }
  final engine = await _size(Directory(p.join(at.temp.path, _engineCache)));
  return StorageReport([
    StoragePart(
      'assistant',
      'Offline assistant',
      await _size(Directory(p.join(at.support.path, 'models'))) +
          speedUp +
          engine,
    ),
    StoragePart(
      'guides',
      'City guides',
      await _size(Directory(p.join(at.documents.path, 'rag'))),
    ),
    StoragePart(
      'eyes',
      'Photo choice',
      await _size(Directory(p.join(at.support.path, 'photo_eyes'))),
    ),
    StoragePart(
      'voice',
      'Voice messages',
      await _size(Directory(p.join(at.support.path, 'chat_voice'))),
    ),
    StoragePart(
      'photos',
      'Profile photo',
      await _size(Directory(p.join(at.documents.path, 'profile_photos'))),
    ),
    StoragePart(
      'data',
      'Chats, alerts and settings',
      await _size(at.databases) +
          await _size(Directory(p.join(at.support.path, 'book_photos'))),
    ),
    StoragePart('cache', 'Cache', await _size(at.temp) - engine),
  ]);
}

/// Deletes temporary files (not the assistant engine's cache). Returns the bytes freed.
Future<int> clearCache(StorageLocations at) async {
  if (!await at.temp.exists()) return 0;
  var freed = 0;
  await for (final e in at.temp.list(followLinks: false)) {
    if (p.basename(e.path) == _engineCache) continue;
    final size = e is Directory
        ? await _size(e)
        : (e is File ? await e.length() : 0);
    try {
      await e.delete(recursive: true);
      freed += size;
    } on FileSystemException {
      // In use (a file being shared right now): left for next time.
    }
  }
  return freed;
}

Future<int> _size(Directory dir) async {
  if (!await dir.exists()) return 0;
  var total = 0;
  try {
    await for (final e in dir.list(recursive: true, followLinks: false)) {
      if (e is File) {
        try {
          total += await e.length();
        } on FileSystemException {
          // Removed while counting.
        }
      }
    }
  } on FileSystemException {
    // Unreadable: counted as far as it could be read.
  }
  return total;
}
