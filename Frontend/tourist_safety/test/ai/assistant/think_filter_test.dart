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

  test('a closing tag that was never opened becomes a new paragraph', () async {
    expect(await run(['It is 30 INR.</th', 'ink>Autos cost', ' 30.']), 'It is 30 INR.\n\nAutos cost 30.');
    expect(await run(['</think>', '\n\nTake the metro.']), 'Take the metro.');
  });

  test('a less-than sign that is not a tag stays', () async {
    expect(await run(['Costs < 50', ' rupees <b>.']), 'Costs < 50 rupees <b>.');
  });

  group('words the server takes back', () {
    Future<String> shown(List<String> pieces) =>
        withoutSpeakerLabel(Stream.fromIterable(pieces)).fold('', withPiece);

    test('the whole answer takes the place of what was shown', () async {
      expect(await shown(['It leaves from ', 'platform 4. ', '${takeBack}See the board.']), 'See the board.');
      expect(await shown(['Let', '${takeBack}Saarthi: See the board.', ' Go.']), 'See the board. Go.');
    });

    test('what stays the same does not move', () {
      const was = 'Your train leaves at 5. It goes from platform 4. ';
      int same(String now) => sameStart(was, now);
      expect(same('Your train leaves at 5. It goes from the west side.'), 'Your train leaves at 5. It goes from '.length);
      expect(same('${was}Go now.'), was.length);
      expect(same('Your train leaves at 5.'), 'Your train leaves at 5.'.length);
      expect(same('Take a cab.'), 0);
    });

    test('an empty one clears the bubble and the answer begins anew', () async {
      expect(await shown(['Let me look that up for you. ', takeBack, 'Saarthi: It ', 'leaves at 5.']), 'It leaves at 5.');
    });
  });
}
