import 'package:flutter_test/flutter_test.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:tourist_safety/features/ai/assistant/assistant_privacy.dart';
import 'package:tourist_safety/features/ai/assistant/chat_v2.dart';
import 'package:tourist_safety/features/ai/assistant/online_assistant.dart';

void main() {
  final now = DateTime(2026, 12, 3, 9);
  LocationEstimate at(Duration age) => LocationEstimate(
        lat: 18.52,
        lon: 73.85,
        accuracyM: 40,
        source: EstimateSource.network,
        atMs: now.subtract(age).millisecondsSinceEpoch,
      );

  test('uses the guardian estimate and the known city, no GPS', () {
    final r = chatRequest(
      message: 'hi',
      userId: 'u1',
      share: const ShareDecision(location: LocationDetail.precise),
      at: at(const Duration(minutes: 5)),
      city: 'Pune',
      now: now,
    );
    final profile = r['user_profile']! as Map<String, Object?>;
    expect(profile['user_id'], 'u1');
    expect(profile['location'], {'latitude': 18.52, 'longitude': 73.85, 'city': 'Pune', 'country_code': 'IN'});
    expect(r['message'], 'hi');
  });

  test('an old or missing position is left out rather than guessed', () {
    final stale = chatRequest(message: 'hi', userId: 'u1', at: at(const Duration(hours: 7)), now: now);
    expect((stale['user_profile']! as Map)['location'], isNull);
    final none = chatRequest(message: 'hi', userId: 'u1', now: now);
    expect((none['user_profile']! as Map)['location'], isNull);
  });

  test('long messages are cut to the backend limit', () {
    final r = chatRequest(message: 'a' * 1500, userId: 'u1', now: now);
    expect((r['message']! as String).length, 1000);
  });

  group('chat v2 request', () {
    const trip = [
      {'name': 'Ooty', 'lat': 11.41, 'lng': 76.69, 'start': '2026-12-20T00:00:00', 'end': '2026-12-22'},
    ];

    test('asks for words as they are written only when they can be taken back', () {
      expect(chatV2Request(message: 'hi', now: now)['can_render'], chatCardTypes.toList());
      expect(chatV2Request(message: 'hi', live: true, now: now)['can_render'], [...chatCardTypes, 'replace']);
    });

    test('sends nothing personal unless shared', () {
      final r = chatV2Request(
        message: 'call me on 9876543210',
        at: at(const Duration(minutes: 5)),
        city: 'Pune',
        trip: trip,
        health: const ['asthma'],
        now: now,
      );
      expect(r.containsKey('location'), isFalse);
      expect(r.containsKey('city'), isFalse);
      expect(r.containsKey('trip'), isFalse);
      expect(r.containsKey('health'), isFalse);
      expect(r['message'], isNot(contains('9876543210')));
    });

    test('city sharing sends the city only; trip stops go without coordinates', () {
      final r = chatV2Request(
        message: 'hi',
        share: const ShareDecision(
          location: LocationDetail.city,
          categories: {ShareCategory.itinerary},
        ),
        at: at(const Duration(minutes: 5)),
        city: 'Pune',
        trip: trip,
        now: now,
      );
      expect(r.containsKey('location'), isFalse);
      expect(r['city'], 'Pune');
      expect(r['trip'], [
        {'name': 'Ooty', 'start': '2026-12-20', 'end': '2026-12-22'},
      ]);
    });

    test('a shared position is rounded as chosen, and only when fresh', () {
      const share = ShareDecision(location: LocationDetail.approximate);
      final r = chatV2Request(message: 'hi', share: share, at: at(const Duration(minutes: 5)), now: now);
      expect(r['location'], {'lat': 18.52, 'lng': 73.85, 'accuracy_m': 1000, 'age_s': 300});
      final old = chatV2Request(message: 'hi', share: share, at: at(const Duration(hours: 7)), now: now);
      expect(old.containsKey('location'), isFalse);
    });
  });
}
