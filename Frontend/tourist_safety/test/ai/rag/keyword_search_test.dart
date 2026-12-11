import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/ai/rag/kb_chunker.dart';
import 'package:tourist_safety/features/ai/rag/keyword_search.dart';

KbChunk c(String id, String text) => KbChunk(id: id, city: 'Pune', section: 's', text: text);

void main() {
  final chunks = [
    c('food', 'In Pune, Food Dining: Misal Pav is a spicy lentil curry served with bread.'),
    c('hospital', 'In Pune, Health Medical entry 1: Hospital Name: Ruby Hall Clinic, open 24 hours near the station.'),
    c('police', 'In Pune, Emergency Contacts: Police: 100. Women helpline: 1091.'),
    c('metro', 'In Pune, Transportation: Pune Metro is the safest way across the city, with CCTV in every coach.'),
  ];

  test('finds the passage that answers the question', () {
    expect(keywordSearch(chunks, 'Which hospital is open at night?').first.id, 'hospital');
    expect(keywordSearch(chunks, 'metro safety').first.id, 'metro');
  });

  test('words every passage shares count for little', () {
    // "Pune" is in every passage; "police" only in one.
    expect(keywordSearch(chunks, 'Pune police number').first.id, 'police');
  });

  test('plural and singular match', () {
    expect(keywordSearch(chunks, 'hospitals').map((c) => c.id), ['hospital']);
  });

  test('no shared word means no passage', () {
    expect(keywordSearch(chunks, 'weather in winter'), isEmpty);
    expect(keywordSearch(chunks, '   '), isEmpty);
  });

  test('returns at most topK', () {
    expect(keywordSearch(chunks, 'in pune the city', topK: 2).length, lessThanOrEqualTo(2));
  });
}
