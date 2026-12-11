import 'package:flutter_test/flutter_test.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:tourist_safety/features/ai/assistant/assistant_privacy.dart';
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
}
