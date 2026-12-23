import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tourist_safety/core/places/place_photos.dart';
import 'package:tourist_safety/core/places/places_client.dart';

const fort = (googleId: 'G1', name: 'Amber Fort', lat: 26.98, lng: 75.85);
const park = (googleId: null, name: 'Central Park', lat: 26.90, lng: 75.80);

void main() {
  late List<http.Request> asked;
  late DateTime now;
  var broken = false;

  PlacePhotos photos() => PlacePhotos(
    now: () => now,
    client: PlacesClient(
      apiKey: 'k',
      appHeaders: () async => const {},
      httpClient: MockClient((r) async {
        asked.add(r);
        if (broken) return http.Response('{}', 500);
        final path = r.url.path;
        if (path.endsWith(':searchText')) {
          return http.Response('{"places":[{"id":"G2"}]}', 200);
        }
        if (path.endsWith('/media'))
          return http.Response('{"photoUri":"//img.test${path.replaceAll('/media', '')}"}', 200);
        return http.Response(
          jsonEncode({
            'photos': [
              {
                'name': '${path.substring(4)}/photos/a',
                'authorAttributions': [
                  {'displayName': 'Asha', 'uri': '//maps.google.com/maps/contrib/1'},
                ],
              },
              {'name': '${path.substring(4)}/photos/b', 'authorAttributions': <Object>[]},
            ],
          }),
          200,
        );
      }),
    ),
  );

  int billed() => asked.where((r) => r.url.path.endsWith('/media')).length;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    asked = [];
    now = DateTime(2026, 12, 23, 9);
    broken = false;
  });

  test('a photo comes with who took it, and is loaded once a day, also after a restart of the app', () async {
    final link = await photos().link(fort, 0);
    expect(link!.url, startsWith('https://img.test/'));
    expect((link.by, link.byLink), ('Asha', 'https://maps.google.com/maps/contrib/1'));
    expect((await photos().link(fort, 0))!.url, link.url);
    expect(billed(), 1);
    now = now.add(const Duration(days: 1));
    await photos().link(fort, 0);
    expect(billed(), 2);
  });

  test('two that ask at the same time share one request, and there is no third photo', () async {
    final p = photos();
    await Future.wait([p.link(fort, 0), p.link(fort, 0)]);
    expect(billed(), 1);
    expect(await p.link(fort, 5), isNull);
    expect((await p.of(fort)).length, 2);
    expect(billed(), 1, reason: 'which photos there are is not billed');
  });

  test('a place without a Google id is looked for right where it is, and only its id is asked for', () async {
    final link = await photos().link(park, 0);
    expect(link!.url, contains('G2'));
    final search = asked.first;
    expect(search.headers['X-Goog-FieldMask'], 'places.id');
    final box = ((jsonDecode(search.body) as Map)['locationRestriction'] as Map)['rectangle'] as Map;
    expect((box['low'] as Map)['latitude'] as double, closeTo(26.90, 0.01));
    expect(
      ((box['low'] as Map)['latitude'] as double) < 26.90 && ((box['high'] as Map)['latitude'] as double) > 26.90,
      isTrue,
    );
    expect(asked[1].headers['X-Goog-FieldMask'], 'photos');
  });

  test('a phone loads only so many photos a day', () async {
    final p = photos();
    PhotoPlace place(int n) => (googleId: 'P$n', name: 'Place $n', lat: null, lng: null);
    for (var n = 0; n < 70; n++) {
      await p.link(place(n), 0);
    }
    expect(billed(), 60);
    expect(await p.link(place(3), 0), isNotNull, reason: 'the ones it has still show');
    now = now.add(const Duration(hours: 21));
    expect(await p.link(place(69), 0), isNotNull);
  });

  test('without an answer there is no photo, and it is not asked for again at once', () async {
    broken = true;
    final p = photos();
    expect(await p.link(fort, 0), isNull);
    final after = asked.length;
    expect(await p.link(fort, 0), isNull);
    expect(asked.length, after);
    broken = false;
    now = now.add(const Duration(minutes: 10));
    expect(await p.link(fort, 0), isNotNull);
  });
}
