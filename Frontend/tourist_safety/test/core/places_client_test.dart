import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tourist_safety/core/places/places_client.dart';

void main() {
  group('PlacesClient', () {
    test('autocomplete posts input with key and parses suggestions', () async {
      late http.Request sent;
      final client = PlacesClient(
        apiKey: 'test-key',
        httpClient: MockClient((req) async {
          sent = req;
          return http.Response(
            jsonEncode({
              'suggestions': [
                {
                  'placePrediction': {
                    'placeId': 'abc',
                    'text': {'text': 'Gateway Of India, Mumbai, India'},
                    'structuredFormat': {
                      'mainText': {'text': 'Gateway Of India'},
                      'secondaryText': {'text': 'Mumbai, India'},
                    },
                  },
                },
                {'queryPrediction': {'text': {'text': 'gateway hotels'}}},
              ],
            }),
            200,
          );
        }),
      );

      final results = await client.autocomplete('Gateway', sessionToken: 's1');

      expect(sent.url.toString(), 'https://places.googleapis.com/v1/places:autocomplete');
      expect(sent.headers['X-Goog-Api-Key'], 'test-key');
      final body = jsonDecode(sent.body) as Map<String, dynamic>;
      expect(body['input'], 'Gateway');
      expect(body['sessionToken'], 's1');
      expect(results, hasLength(1));
      expect(results.single.placeId, 'abc');
      expect(results.single.primaryText, 'Gateway Of India');
      expect(results.single.secondaryText, 'Mumbai, India');
      expect(results.single.fullText, 'Gateway Of India, Mumbai, India');
    });

    test('details requests a field mask and parses location, name and city', () async {
      late http.Request sent;
      final client = PlacesClient(
        apiKey: 'k',
        httpClient: MockClient((req) async {
          sent = req;
          return http.Response(
            jsonEncode({
              'id': 'abc',
              'displayName': {'text': 'Gateway Of India'},
              'formattedAddress': 'Apollo Bandar, Colaba, Mumbai',
              'location': {'latitude': 18.9219841, 'longitude': 72.8346543},
              'addressComponents': [
                {'longText': 'Mumbai', 'shortText': 'Mumbai', 'types': ['locality', 'political']},
              ],
            }),
            200,
          );
        }),
      );

      final place = await client.details('abc', sessionToken: 's1');

      expect(sent.url.path, '/v1/places/abc');
      expect(sent.url.queryParameters['sessionToken'], 's1');
      expect(sent.headers['X-Goog-FieldMask'], contains('location'));
      expect(place!.name, 'Gateway Of India');
      expect(place.latitude, closeTo(18.92198, 1e-5));
      expect(place.longitude, closeTo(72.83465, 1e-5));
      expect(place.city, 'Mumbai');
    });

    test('non-200 responses throw PlacesException', () async {
      final client = PlacesClient(
        apiKey: 'k',
        httpClient: MockClient((_) async => http.Response('{"error":{"message":"denied"}}', 403)),
      );
      expect(() => client.autocomplete('x'), throwsA(isA<PlacesException>()));
    });
  });
}
