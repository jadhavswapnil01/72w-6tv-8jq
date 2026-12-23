import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tourist_safety/features/ai/rag/city_guides.dart';
import 'package:tourist_safety/features/ai/rag/guide_sync.dart';
import 'package:tourist_safety/features/guide/city_pack.dart';

Map<String, Object?> pack({int version = 1, List<Object?> facts = const []}) => {
  'version': version,
  'city': {'id': 7, 'name': 'Ooty'},
  'sections': [
    {'slug': 'see', 'title': 'What to see', 'body': 'The lake and the garden.'},
    {'slug': 'broken', 'body': 'x', 'fact_ids': 'none'},
  ],
  'places': [
    {'id': 1, 'name': 'Ooty Lake', 'category': 'sight'},
    {'name': 'No number'},
  ],
  'facts': facts,
};

Map<String, Object?> fact(int id, Object? at) => {
  'id': id, 'text': 'Boating opens at 9', //
  'cite': [
    {'url': 'https://youtu.be/x', 'at': at, 'kind': 'youtube'},
  ],
};

void main() {
  test('one bad fact is dropped, the guide stays', () {
    final p = CityPack.fromJson(pack(facts: [fact(1, 5), {'text': 'no id'}, {'id': 'two'}, 'junk', fact(4, null)]));
    expect(p.facts.keys, [1, 4]);
    expect(p.places.map((x) => x.name), ['Ooty Lake']);
    expect(p.sections.map((x) => x.slug), ['see']);
    expect(p.hasGuide, isTrue);
  });

  test('cite.at accepts 222 and "3:42"', () {
    final p = CityPack.fromJson(pack(facts: [fact(1, 222), fact(2, '3:42'), fact(3, '1:02:03'), fact(4, 'near the end')]));
    expect([for (final f in p.facts.values) f.cites.single.at], [222, 222, 3723, null]);
  });

  test('the list names why a guide is missing', () {
    expect(PackProblem.of(const FormatException()), 'Could not be read');
    expect(PackProblem.of(const SocketException('down')), 'No internet');
    expect(PackProblem.of(TimeoutException('slow')), 'No internet');
    expect(const PackProblem('Ooty', PackProblem.notMade).canRetry, isFalse);
  });

  group('on the phone', () {
    late Directory dir;
    late http.Response answer;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      dir = await Directory.systemTemp.createTemp('packs');
    });
    tearDown(() => dir.delete(recursive: true));
    CityGuides guides() => CityGuides(
      client: MockClient((_) async => answer),
      baseUrl: () => 'https://api.example',
      headers: () async => const {},
      directory: () async => dir,
      openIndex: (_) async => null,
    );

    test('a guide fetched while the app was closed is taken in, an older one is not', () async {
      final g = guides();
      final inbox = await Directory('${dir.path}/inbox/packs').create(recursive: true);
      Future<void> arrives(int version) =>
          File('${inbox.path}/city-7.json').writeAsString(jsonEncode(pack(version: version)));
      await arrives(3);
      expect(await g.importPacks(inbox), [7]);
      expect(await g.packVersions(), {7: 3});
      await arrives(2);
      expect(await g.importPacks(inbox), isEmpty);
      expect(await g.packVersions(), {7: 3});
      expect(inbox.listSync(), isEmpty);
    });

    test('an unreadable download never replaces the guide on the phone', () async {
      final g = guides();
      answer = http.Response(jsonEncode(pack(version: 1)), 200);
      expect(await g.downloadPack(7), 1);
      answer = http.Response('<html>sign in</html>', 200);
      await expectLater(g.downloadPack(7, have: 1), throwsFormatException);
      expect(await (await g.packFile(7)).readAsString(), contains('Ooty Lake'));
      answer = http.Response('{"detail":"being prepared"}', 404);
      expect(await g.downloadPack(8), isNull);
    });
  });
}
