import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/people/person_photos.dart';

void main() {
  late Directory dir;
  late DateTime now;
  late List<String> fetched;
  late Map<String, Object?> server; // bytes, null (no photo) or an error

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('photos');
    now = DateTime(2026, 12, 3, 12);
    fetched = [];
    server = {};
  });
  tearDown(() => dir.delete(recursive: true));

  PersonPhotos photos() => PersonPhotos(
        fetch: (id) async {
          fetched.add(id);
          final v = server[id];
          if (v is Exception) throw v;
          return v as Uint8List?;
        },
        dir: () async => dir,
        now: () => now,
      );

  test('each person has their own photo, fetched once', () async {
    server = {'asha': Uint8List.fromList([1]), 'ravi': Uint8List.fromList([2])};
    final p = photos();
    final a = await p.photo('asha');
    final r = await p.photo('ravi');
    expect(await a!.readAsBytes(), [1]);
    expect(await r!.readAsBytes(), [2]);
    await p.photo('asha');
    expect(fetched, ['asha', 'ravi']);
  });

  test('a fresh copy on the phone is used without asking the server', () async {
    server = {'asha': Uint8List.fromList([1])};
    await photos().photo('asha');
    now = now.add(const Duration(hours: 3));
    expect(await (await photos().photo('asha'))!.readAsBytes(), [1]);
    expect(fetched, ['asha']);
  });

  test('a day later it is fetched again', () async {
    server = {'asha': Uint8List.fromList([1])};
    await photos().photo('asha');
    now = now.add(const Duration(days: 2));
    server = {'asha': Uint8List.fromList([9])};
    expect(await (await photos().photo('asha'))!.readAsBytes(), [9]);
  });

  test('no photo: none, and the old one goes', () async {
    server = {'asha': Uint8List.fromList([1])};
    await photos().photo('asha');
    now = now.add(const Duration(days: 2));
    server = {'asha': null};
    expect(await photos().photo('asha'), isNull);
  });

  test('offline: the old copy rather than nothing', () async {
    server = {'asha': Uint8List.fromList([1])};
    await photos().photo('asha');
    now = now.add(const Duration(days: 2));
    server = {'asha': const SocketException('offline')};
    expect(await (await photos().photo('asha'))!.readAsBytes(), [1]);
  });

  test('a failed fetch is tried again next time it is asked for', () async {
    server = {'asha': const SocketException('offline')};
    final p = photos();
    expect(await p.photo('asha'), isNull);
    server = {'asha': Uint8List.fromList([1])};
    expect(await p.photo('asha'), isNotNull);
  });
}
