import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/ai/assistant/think_filter.dart';

Future<String> run(List<String> tokens) => withoutThinking(Stream.fromIterable(tokens)).join();

void main() {
  test('plain text passes through', () async {
    expect(await run(['Take ', 'the metro.']), 'Take the metro.');
  });

  test('a thinking block split across tokens is dropped', () async {
    expect(await run(['<th', 'ink>The user wants', ' a route.</th', 'ink>\n\nTake', ' the metro.']), 'Take the metro.');
  });

  test('an unfinished thinking block shows nothing', () async {
    expect(await run(['<think>still deciding']), '');
  });

  test('a less-than sign that is not a tag stays', () async {
    expect(await run(['Costs < 50', ' rupees <b>.']), 'Costs < 50 rupees <b>.');
  });
}
