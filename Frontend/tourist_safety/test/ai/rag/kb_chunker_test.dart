import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/ai/rag/kb_chunker.dart';

void main() {
  final guide = <String, Object?>{
    'metadata': {'guide_version': '3.0', 'city_name': 'Pune'},
    'safety_overview': {'overall_safety_rating': 3.7, 'safety_level_description': 'Level 2 - Exercise Increased Caution'},
    'geographical_safety': {
      'high_risk_areas': [
        {'area_name': 'Shivaji Nagar', 'safety_narrative': 'Busy around the bus stand at night; watch for pickpockets.'},
        {'area_name': 'Swargate', 'tips': ['Keep bags in front', 'Use prepaid autos']},
      ],
    },
    'emergency_contacts': {'universal_emergency_number': '112', 'police': '100'},
    'disclaimer': 'Information may change; confirm with local authorities before travel.',
  };

  test('flattens sections into sentences that name the city and the section', () {
    final chunks = chunkGuide(guide, 'Pune');
    final texts = chunks.map((c) => c.text).toList();
    expect(texts, contains(startsWith('In Pune, regarding Safety Overview: Overall Safety Rating: 3.7.')));
    expect(texts, contains(contains('Geographical Safety - High Risk Areas entry 1: Area Name: Shivaji Nagar.')));
    expect(texts, contains(contains('Tips: Keep bags in front, Use prepaid autos.')));
    expect(texts, contains(contains('Universal Emergency Number: 112.')));
    expect(texts, contains(startsWith('In Pune, Disclaimer: Information may change')));
    expect(chunks.first.city, 'Pune');
    expect(chunks.map((c) => c.section), contains('Geographical Safety - High Risk Areas'));
  });

  test('skips metadata and leaves the guide untouched', () {
    final chunks = chunkGuide(guide, 'Pune');
    expect(chunks.any((c) => c.text.contains('Guide Version')), isFalse);
    expect(guide.containsKey('metadata'), isTrue);
  });

  test('ids are stable and unique per city', () {
    final a = chunkGuide(guide, 'Pune');
    final b = chunkGuide(guide, 'Pune');
    expect(a.map((c) => c.id), b.map((c) => c.id));
    expect(a.map((c) => c.id).toSet().length, a.length);
    expect(a.first.id, startsWith('pune-'));
    expect(chunkGuide(guide, 'New Delhi').first.id, startsWith('new_delhi-'));
  });

  test('long entries split at sentences under the embedder limit', () {
    final sentence = 'Sinhagad Fort is busy on weekends and the road gets crowded after rain. ';
    final long = {'tourism': {'fort_notes': List.filled(60, sentence).join()}};
    final chunks = chunkGuide(long, 'Pune');
    expect(chunks.length, greaterThan(1));
    for (final c in chunks) {
      expect(c.text.length, lessThanOrEqualTo(kbChunkMaxChars));
      expect(c.text, startsWith('In Pune, regarding Tourism: '));
    }
    final words = chunks.map((c) => 'Sinhagad'.allMatches(c.text).length).fold(0, (a, b) => a + b);
    expect(words, 60);
  });

  test('chunks survive saving', () {
    final c = chunkGuide(guide, 'Pune').first;
    final back = KbChunk.fromJson(c.toJson());
    expect((back.id, back.city, back.section, back.text), (c.id, c.city, c.section, c.text));
  });
}
