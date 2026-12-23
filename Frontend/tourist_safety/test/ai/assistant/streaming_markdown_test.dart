import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/features/ai/assistant/streaming_markdown.dart';
import 'package:tourist_safety/widgets/chat/markdown_message.dart';

void main() {
  test('a sentence flows in word by word and is there within half a second', () {
    fakeAsync((clock) {
      final shown = <String>[];
      var done = false;
      final pump = ChunkPump(onFlush: shown.add)..add('Take the blue line to Egmore and walk for five minutes to the museum. ');
      pump.drained().then((_) => done = true);
      clock.elapse(const Duration(milliseconds: 120));
      expect(shown.length, greaterThan(1));
      expect(shown.every((s) => s.endsWith(' ')), isTrue, reason: 'no half words');
      expect(done, isFalse);
      clock.elapse(const Duration(milliseconds: 400));
      expect(shown.join(), 'Take the blue line to Egmore and walk for five minutes to the museum. ');
      expect(done, isTrue);
      expect(clock.periodicTimerCount, 0);
    });
  });

  test('words that come faster do not pile up, and stopping shows all that came', () {
    fakeAsync((clock) {
      var shown = '';
      final pump = ChunkPump(onFlush: (s) => shown += s);
      final sentence = 'It opens at nine and closes at five. ' * 4;
      for (var i = 0; i < 10; i++) {
        pump.add(sentence);
        clock.elapse(const Duration(milliseconds: 100));
      }
      expect(sentence.length * 10 - shown.length, lessThan(sentence.length * 5));
      pump.flush();
      expect(shown, sentence * 10);
    });
  });

  test('an answer always ends, however few letters are left for the last step', () {
    // Seen on a phone (3.3.0): it stood still inside the last sentence and the stop button stayed.
    fakeAsync((clock) {
      for (var last = 0; last < 60; last++) {
        final text = '${'Lotus Corner is 900 m away and open until 22:00. ' * 4}(012345 ${'0' * last}';
        var shown = '', done = false;
        final pump = ChunkPump(onFlush: (s) => shown += s)..add(text);
        pump.drained().then((_) => done = true);
        clock.elapse(const Duration(seconds: 1));
        expect((shown, done), (text, true), reason: '$last letters after the last space');
      }
    });
  });

  testWidgets('bold words are bold while they are written, without the marks', (t) async {
    Future<List<String>> tail(String text) async {
      await t.pumpWidget(MaterialApp(home: Scaffold(body: StreamingMarkdown(text: text, streaming: true))));
      return [for (final m in t.widgetList<MarkdownMessageWidget>(find.byType(MarkdownMessageWidget))) m.text];
    }

    expect(await tail('Go now.\n\n- **City'), ['Go now.', '- **City**']);
    expect(await tail('- **City Palace** is **'), ['- **City Palace** is ']);
    expect(await tail('- **City Palace** is open'), ['- **City Palace** is open']);
  });
}
