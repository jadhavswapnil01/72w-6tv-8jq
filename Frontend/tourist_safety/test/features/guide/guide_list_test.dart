import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tourist_safety/features/ai/rag/city_guides.dart';
import 'package:tourist_safety/features/ai/rag/guide_sync.dart';
import 'package:tourist_safety/features/guide/city_pack.dart';
import 'package:tourist_safety/features/guide/guide_list.dart';

Map<String, Object?> town(int id, String name, {String status = 'ready', int version = 3, double lat = 20, double lng = 78}) => {
  'city_id': id,
  'name': name,
  'state': 'Maharashtra',
  'lat': lat,
  'lng': lng,
  'status': status,
  'sections': status == 'writing' ? 0 : 9,
  'of': 12,
  'places': status == 'writing' ? 0 : 84,
  'bytes': 118000,
  'version': status == 'writing' ? 0 : version,
  'legacy': {'name': name, 'version': 1},
};

CityPack pack(int id, String name, {int version = 3}) => CityPack.fromJson({
  'version': version,
  'city': {'id': id, 'name': name, 'lat': 11.4, 'lng': 76.7},
  'sections': [
    {'slug': 'food', 'title': 'Food', 'body': 'Eat well.'},
  ],
});

PlannedGuide plan(int id, String reason) => PlannedGuide(cityId: id, city: '', reason: reason, download: 'now');

void main() {
  test('on this phone, your trip, near you, others: always in this order', () {
    final groups = arrangeGuides(
      server: [
        town(1, 'Agra', lat: 27.2),
        town(2, 'Nashik', lat: 18.9, lng: 74.1),
        town(3, 'Kota', status: 'writing', lat: 25),
        town(4, 'Hampi', lat: 15.3),
        town(5, 'Ooty', version: 4),
        town(6, 'Pune', lat: 18.5, lng: 73.9),
      ],
      packs: [pack(5, 'Ooty'), pack(7, 'Mysuru')],
      planned: [plan(6, 'here'), plan(4, 'next'), plan(7, 'trip')],
      here: (18.5, 73.9),
    );
    expect(
      [for (final (g, list) in groups) '${g.name}: ${list.map((x) => x.name).join(', ')}'],
      ['phone: Mysuru, Ooty', 'trip: Hampi', 'near: Pune, Nashik', 'more: Agra, Kota'],
    );
    final all = {for (final (_, list) in groups) for (final g in list) g.name: g};
    expect((all['Ooty']!.newer, all['Ooty']!.canGet), (true, true));
    expect((all['Mysuru']!.newer, all['Mysuru']!.canGet), (false, false), reason: 'the server does not list it, the phone has it');
    expect(all['Kota']!.canGet, isFalse, reason: 'nothing is written yet');
    expect(all['Pune']!.here, isTrue);
  });

  group('the list on the screen', () {
    late Directory dir;
    late List<String> asked;
    var status = 200;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      dir = await Directory.systemTemp.createTemp('guides');
      asked = [];
      status = 200;
    });
    tearDown(() => dir.delete(recursive: true));

    CityGuides guides() => CityGuides(
      client: MockClient((r) async {
        asked.add(r.url.path);
        if (r.url.path == '/v2/kb/guides') {
          return http.Response(jsonEncode({'guides': [town(2, 'Nashik'), town(3, 'Kota', status: 'writing')]}), 200);
        }
        if (status != 200) return http.Response('', status);
        return r.url.path.endsWith('/pack')
            ? http.Response(jsonEncode({'version': 3, 'city': {'id': 2, 'name': 'Nashik'}, 'sections': const []}), 200)
            : http.Response(jsonEncode({'data': {'food': 'Eat misal.'}}), 200);
      }),
      baseUrl: () => 'https://saarthi.test',
      headers: () async => const {},
      directory: () async => dir,
      openIndex: (_) async => null,
    );

    Future<void> show(WidgetTester tester, CityGuides g) async {
      await tester.runAsync(() async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: GuideList(
                guides: g,
                packs: () async => (await g.packVersions()).isEmpty ? const [] : [pack(2, 'Nashik')],
                position: () async => null,
              ),
            ),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 150));
      });
      await tester.pump();
    }

    testWidgets('one button brings the guide and its passages; an unwritten guide has none', (tester) async {
      await show(tester, guides());
      expect(find.text('First pages in a few minutes, they come by themselves'), findsOneWidget);
      expect(find.text('Get'), findsOneWidget);
      asked.clear();
      await tester.runAsync(() async {
        await tester.tap(find.text('Get'));
        await Future<void>.delayed(const Duration(milliseconds: 400));
      });
      await tester.pump();
      expect(asked, ['/v2/cities/2/kb/pack', '/knowledge-base/get-kb-json/Nashik']);
      expect(find.text('On this phone'), findsOneWidget);
      expect(find.text('Get'), findsNothing);
    });

    testWidgets('a refused sign-in says what to do', (tester) async {
      await show(tester, guides());
      status = 401;
      await tester.runAsync(() async {
        await tester.tap(find.text('Get'));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pump();
      expect(find.text('Sign in again'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
    });
  });
}
