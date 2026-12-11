import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/people/group_photos.dart';

void main() {
  late Directory dir;
  late List<String> fetched;
  late Map<String, Object?> server; // ({bytes, version}), null (none) or an error

  late List<GroupPhotos> made;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('groups');
    fetched = [];
    server = {};
    made = [];
  });
  tearDown(() async {
    for (final p in made) {
      await p.settled;
    }
    await dir.delete(recursive: true);
  });

  GroupPhotos photos() {
    final p = GroupPhotos(
      fetch: (id) async {
        fetched.add(id);
        final v = server[id];
        if (v is Exception) throw v;
        return v as GroupPhoto?;
      },
      dir: () async => dir,
    );
    made.add(p);
    return p;
  }

  GroupPhoto jpeg(int byte, int version) => (bytes: Uint8List.fromList([byte]), version: version);

  test('a version is fetched once, and a new version fetches again', () async {
    final p = photos()..seen('goa', 1);
    server = {'goa': jpeg(1, 1)};
    expect(await (await p.photo('goa'))!.readAsBytes(), [1]);
    await p.photo('goa');
    expect(fetched, ['goa']);
    p.seen('goa', 2);
    server = {'goa': jpeg(2, 2)};
    expect(await (await p.photo('goa'))!.readAsBytes(), [2]);
    expect(fetched, ['goa', 'goa']);
  });

  test('news of one group right after a start does not forget the others on the phone', () async {
    server = {'goa': jpeg(1, 1)};
    final first = photos()..seen('goa', 1);
    await first.photo('goa');
    // The app starts again; the conversation list names another group before any avatar shows.
    final again = photos()..seen('jaipur', 5);
    await Future<void>.delayed(Duration.zero);
    expect(await (await again.photo('goa'))!.readAsBytes(), [1]);
    expect(fetched, ['goa'], reason: 'the photo on the phone is still current');
    final third = photos();
    await third.photo('goa');
    expect(fetched, ['goa'], reason: 'and the saved list still has it');
  });

  test('the saved list is never caught half written, and ends with every group', () async {
    final p = photos();
    await p.photo('none-yet');
    final file = File('${dir.path}/versions.json');
    final torn = <String>[];
    var writing = true;
    final reader = () async {
      while (writing) {
        if (file.existsSync()) {
          try {
            final raw = file.readAsStringSync();
            if (raw.isEmpty) {
              torn.add('(empty)');
            } else {
              jsonDecode(raw);
            }
          } on FormatException catch (e) {
            torn.add('$e');
          } on FileSystemException {
            // Being replaced at this instant: fine, the next read sees the new list.
          }
        }
        await Future<void>.delayed(Duration.zero);
      }
    }();
    for (var i = 0; i < 200; i++) {
      p.seen('group-$i', i + 1);
      if (i % 10 == 0) await Future<void>.delayed(Duration.zero);
    }
    await p.settled;
    writing = false;
    await reader;
    expect(torn, isEmpty, reason: 'a reader saw a broken list');
    final saved = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    expect(saved, hasLength(201), reason: 'the last save has them all');
    expect(saved['group-199'], 200);
  });

  test('a group known to have no photo is not asked for', () async {
    final p = photos()..seen('goa', null);
    expect(await p.photo('goa'), isNull);
    expect(fetched, isEmpty);
  });

  test('not yet known: asked once; the answer is remembered', () async {
    final p = photos();
    server = {'goa': null};
    expect(await p.photo('goa'), isNull);
    expect(await p.photo('goa'), isNull);
    expect(fetched, ['goa']);
  });

  test('the version the server sends is remembered, even across app starts', () async {
    server = {'goa': jpeg(7, 5)};
    await photos().photo('goa');
    final again = photos();
    expect(await (await again.photo('goa'))!.readAsBytes(), [7]);
    expect(fetched, ['goa'], reason: 'the second start used the copy on the phone');
  });

  test('offline after a change: the older photo rather than none', () async {
    final p = photos()..seen('goa', 1);
    server = {'goa': jpeg(1, 1)};
    await p.photo('goa');
    p.seen('goa', 2);
    server = {'goa': const SocketException('offline')};
    expect(await (await p.photo('goa'))!.readAsBytes(), [1]);
  });

  test('a change tells the avatars showing it', () async {
    final p = photos();
    var told = 0;
    p.addListener(() => told++);
    p.seen('goa', 1);
    p.seen('goa', 1);
    p.seen('goa', null);
    expect(told, 2);
  });

  test('news heard before the saved list is read is on disk once settled', () async {
    final p = photos();
    p.seen('goa', 3); // the list is still being read: this news waits for it, then is saved
    await p.settled;
    final saved = File('${dir.path}/versions.json');
    expect(saved.existsSync(), isTrue, reason: 'settled returned before that save: the folder was still being written');
    expect(jsonDecode(saved.readAsStringSync()), {'goa': 3});
  });
}
