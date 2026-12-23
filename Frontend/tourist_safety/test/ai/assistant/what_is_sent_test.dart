import 'package:flutter_test/flutter_test.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:tourist_safety/features/ai/assistant/assistant_models.dart';
import 'package:tourist_safety/features/ai/assistant/assistant_privacy.dart';
import 'package:tourist_safety/features/ai/assistant/assistant_router.dart' show AnswerSource;
import 'package:tourist_safety/features/ai/assistant/chat_v2.dart';

void main() {
  final now = DateTime(2026, 12, 26, 14);

  test('an old town is sent with its age, a position with its age and accuracy', () {
    final town = chatV2Request(
      message: 'what now?',
      share: const ShareDecision(location: LocationDetail.city),
      city: 'Ooty',
      citySeenAt: now.subtract(const Duration(hours: 9)),
      now: now,
    );
    expect(town['city'], 'Ooty');
    expect(town['city_age_s'], 9 * 3600);

    final point = chatV2Request(
      message: 'what now?',
      share: const ShareDecision(location: LocationDetail.precise),
      at: LocationEstimate(
        lat: 12.9716,
        lon: 77.5946,
        accuracyM: 14.6,
        source: EstimateSource.gps,
        atMs: now.subtract(const Duration(minutes: 4)).millisecondsSinceEpoch,
      ),
      now: now,
    );
    expect(point['location'], {'lat': 12.9716, 'lng': 77.5946, 'accuracy_m': 15, 'age_s': 240});
  });

  test('a position goes with every question about here, now, there or how to get somewhere', () {
    for (final q in [
      'what can I do here now',
      'how do I get there',
      'how to reach the bus stand',
      'medical shop near me',
      'I am bored, what is around',
      'which auto to take to MG Road',
      'is it going to rain now',
      'yahan kya khau',
      'nearest petrol pump',
      'I missed my train, what should I do now',
    ]) {
      expect(classify(q), contains(ShareCategory.location), reason: q);
    }
    for (final q in ['tell me about Hampi', 'what is a chart in railways', 'thanks']) {
      expect(classify(q), isNot(contains(ShareCategory.location)), reason: q);
    }
  });

  test('looking for a place to buy medicine or see a doctor does not send health data', () {
    for (final q in ['medical shop near me', 'nearest hospital', 'where is a pharmacy', 'any doctor open now?']) {
      expect(classify(q), isNot(contains(ShareCategory.health)), reason: q);
    }
    for (final q in ['can I take this medicine with my asthma', 'I feel sick', 'is the altitude a problem for me']) {
      expect(classify(q), contains(ShareCategory.health), reason: q);
    }
  });

  test('a question about their own journey or day may use the trip, and the server is told whether it may', () {
    for (final q in [
      'which coach and seat am I in?',
      'when does my train leave',
      'is my PNR confirmed',
      'what should we do tomorrow',
      'I missed the train, what now?',
      'add Hampi to my trip',
      'meri train kab hai',
    ]) {
      expect(classify(q), contains(ShareCategory.itinerary), reason: q);
    }
    for (final q in ['who built the Taj Mahal', 'medical shop near me', 'thanks', 'is tap water safe here']) {
      expect(classify(q), isNot(contains(ShareCategory.itinerary)), reason: q);
    }
    expect(chatV2Request(message: 'q', now: now)['use_trip'], isFalse);
    expect(
      chatV2Request(message: 'q', share: const ShareDecision(categories: {ShareCategory.itinerary}), now: now)['use_trip'],
      isTrue,
    );
  });

  test('a question that failed is not sent with the next one', () {
    AssistantMessage m(String id, AssistantRole role, String text, {bool failed = false}) => AssistantMessage(
      id: id,
      conversationId: 'c',
      role: role,
      text: text,
      failed: failed,
      source: AnswerSource.online,
      createdAt: 0,
    );
    final sent = historyFor([
      m('1', AssistantRole.user, 'What is Hampi?'),
      m('2', AssistantRole.assistant, 'A ruined city.'),
      m('3', AssistantRole.user, 'how do I reach it'),
      m('4', AssistantRole.assistant, 'No answer', failed: true),
      m('5', AssistantRole.user, 'best time to go?'),
      m('6', AssistantRole.assistant, 'October to March.'),
    ]);
    expect([for (final t in sent) t.text], ['What is Hampi?', 'A ruined city.', 'best time to go?', 'October to March.']);
  });
}
