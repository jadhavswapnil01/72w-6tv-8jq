import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tourist_safety/features/settings/storage_usage.dart';

void main() {
  late Directory root;
  late StorageLocations at;

  Future<void> put(String path, int bytes) async {
    final f = File(p.join(root.path, path));
    await f.parent.create(recursive: true);
    await f.writeAsBytes(List.filled(bytes, 1));
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('storage_test');
    at = StorageLocations(
      support: Directory(p.join(root.path, 'files')),
      documents: Directory(p.join(root.path, 'app_flutter')),
      temp: Directory(p.join(root.path, 'cache')),
      databases: Directory(p.join(root.path, 'databases')),
    );
  });
  tearDown(() => root.delete(recursive: true));

  test('what the app keeps, by what it is for', () async {
    await put('files/models/a.litertlm', 3000);
    await put('files/a.litertlm_1_2.xnnpack_cache', 500);
    await put('cache/flutter_edge_ai/emb/x', 200);
    await put('app_flutter/rag/delhi.bin', 40);
    await put('files/chat_voice/v1.m4a', 30);
    await put('app_flutter/profile_photos/me.jpg', 20);
    await put('databases/app.db', 10);
    await put('cache/img/1.jpg', 7);

    final r = await measureStorage(at);
    int of(String id) => r.parts.firstWhere((c) => c.id == id).bytes;
    expect(of('assistant'), 3700, reason: 'models, their speed-up file and the engine cache');
    expect(of('guides'), 40);
    expect(of('voice'), 30);
    expect(of('photos'), 20);
    expect(of('data'), 10);
    expect(of('cache'), 7, reason: 'the engine cache is the assistant, not clearable cache');
    expect(r.total, 3807);
  });

  test('folders that do not exist yet count as nothing', () async {
    final r = await measureStorage(at);
    expect(r.total, 0);
  });

  test('clearing the cache leaves the assistant engine cache alone and says what it freed', () async {
    await put('cache/img/1.jpg', 7);
    await put('cache/share.pdf', 5);
    await put('cache/flutter_edge_ai/emb/x', 200);
    expect(await clearCache(at), 12);
    expect(await File(p.join(root.path, 'cache/flutter_edge_ai/emb/x')).exists(), isTrue);
    expect(await Directory(p.join(root.path, 'cache/img')).exists(), isFalse);
    expect((await measureStorage(at)).parts.firstWhere((c) => c.id == 'cache').bytes, 0);
  });
}
