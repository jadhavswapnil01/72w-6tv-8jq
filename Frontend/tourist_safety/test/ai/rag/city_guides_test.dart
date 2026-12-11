import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tourist_safety/features/ai/rag/city_guides.dart';
import 'package:tourist_safety/features/ai/rag/kb_chunker.dart';

class FakeIndex implements GuideIndex {
  FakeIndex({this.failSearch = false});
  final bool failSearch;
  List<KbChunk> built = [];
  bool disposed = false;
  @override
  Future<void> build(
    List<KbChunk> chunks, {
    int startAt = 0,
    bool Function()? shouldStop,
    void Function(int done, int total)? onProgress,
    Future<void> Function(int done)? onCheckpoint,
  }) async {
    built = chunks;
    onProgress?.call(chunks.length, chunks.length);
  }
  @override
  Future<List<String>> search(String query, int topK) async {
    if (failSearch) throw StateError('embedder closed');
    return [for (final c in built.reversed) c.id].take(topK).toList();
  }
  @override
  Future<void> dispose() async => disposed = true;
}

const guide = {
  'metadata': {'city_name': 'Pune'},
  'health_medical': {
    'tier_1_hospitals': [
      {'hospital_name': 'Ruby Hall Clinic', 'hospital_narrative': 'Open 24 hours near the railway station.'},
    ],
  },
  'transportation': {'metro_overview': 'Pune Metro is the safest way across the city, with CCTV in every coach.'},
};

void main() {
  late Directory dir;
  late List<Uri> requests;

  http.Client server() => MockClient((req) async {
        requests.add(req.url);
        if (req.url.path.endsWith('/knowledge-base/list')) {
          return http.Response(
            jsonEncode({
              'knowledge_bases': [
                {'city_name': 'Pune', 'version': 2, 'file_size_bytes': 115238, 'description': 'Pune guide'},
              ],
            }),
            200,
          );
        }
        if (req.url.path.endsWith('/knowledge-base/get-kb-json/Pune')) {
          return http.Response(jsonEncode({'city_name': 'Pune', 'version': 2, 'data': guide}), 200);
        }
        return http.Response('not found', 404);
      });

  CityGuides guides({GuideIndex? index}) => CityGuides(
        client: server(),
        baseUrl: () => 'https://api.example',
        headers: () async => const {},
        directory: () async => dir,
        openIndex: (location) async => index,
      );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('guides');
    requests = [];
  });
  tearDown(() => dir.delete(recursive: true));

  test('lists the guides the server has', () async {
    final list = await guides().available();
    expect(list.single.city, 'Pune');
    expect(list.single.version, 2);
    expect(list.single.sizeBytes, 115238);
    expect(requests.single.toString(), 'https://api.example/knowledge-base/list');
  });

  test('without an embedder a downloaded guide is searched by keyword, and kept', () async {
    final g = guides();
    await g.download((await g.available()).single);
    expect(g.states.value['Pune']!.status, GuideStatus.keywordOnly);
    expect(g.states.value['Pune']!.passages, 2);
    expect((await g.search('which hospital is open at night')).first.text, contains('Ruby Hall Clinic'));

    final again = guides();
    await again.restore();
    expect(again.states.value['Pune']!.version, 2);
    expect((await again.search('metro')).single.text, contains('Pune Metro'));
  });

  test('with an embedder the guide is indexed and searched through the index', () async {
    final index = FakeIndex();
    final g = guides(index: index);
    await g.download((await g.available()).single);
    expect(index.built, isEmpty, reason: 'a download no longer builds an index on the phone');
    await g.indexCity('Pune');
    expect(index.built.map((c) => c.id), ['pune-0', 'pune-1']);
    expect(g.states.value['Pune']!.status, GuideStatus.ready);
    // The fake ranks in reverse order: the result follows the index, not keywords.
    expect((await g.search('hospital', topK: 1)).single.id, 'pune-1');
  });

  test('a failing index search falls back to keywords', () async {
    final g = guides(index: FakeIndex(failSearch: true));
    await g.download((await g.available()).single);
    expect((await g.search('hospital')).first.text, contains('Ruby Hall'));
  });

  test('removing a guide deletes its files and state', () async {
    final index = FakeIndex();
    final g = guides(index: index);
    await g.download((await g.available()).single);
    await g.remove('Pune');
    expect(g.states.value, isEmpty);
    expect(dir.listSync(), isEmpty);
    expect(await g.search('hospital'), isEmpty);
  });

  test('a failed download says so and keeps nothing', () async {
    final g = guides();
    await expectLater(g.download(const GuideInfo(city: 'Goa', version: 1, sizeBytes: 1)), throwsA(isA<GuideException>()));
    expect(g.states.value['Goa']!.status, GuideStatus.failed);
    expect(dir.listSync(), isEmpty);
  });
}
