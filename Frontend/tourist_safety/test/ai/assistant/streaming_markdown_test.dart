import 'dart:math' as math;

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/features/ai/assistant/streaming_markdown.dart';
import 'package:tourist_safety/widgets/chat/markdown_message.dart';

void main() {
  test('sentences that come now and then flow as if written in one go', () {
    fakeAsync((clock) {
      const sentence = 'Take the blue line to Egmore and walk for five minutes to the museum, it opens at nine. ';
      final shown = <String>[], at = <int>[];
      final pump = ChunkPump(
        onFlush: (s) {
          shown.add(s);
          at.add(clock.elapsed.inMilliseconds);
        },
      );
      for (final wait in [900, 1400, 100, 1200]) {
        pump.add(sentence);
        clock.elapse(Duration(milliseconds: wait));
      }
      var done = false;
      pump.finish().then((_) => done = true);
      clock.elapse(const Duration(seconds: 2));
      expect((shown.join(), done), (sentence * 4, true));
      expect(shown.every((s) => s.endsWith(' ')), isTrue, reason: 'no half words');
      expect([for (var i = 1; i < at.length; i++) at[i] - at[i - 1]].reduce(math.max), lessThan(300), reason: 'it stood still');
      expect(clock.periodicTimerCount, 0);
    });
  });

  test('a long answer that is there at once does not take long, and stopping shows all that came', () {
    fakeAsync((clock) {
      final long = 'It opens at nine and closes at five. ' * 60;
      var shown = '';
      ChunkPump(onFlush: (s) => shown += s)
        ..add(long)
        ..finish();
      clock.elapse(const Duration(milliseconds: 1900));
      expect(shown, long);
      shown = '';
      ChunkPump(onFlush: (s) => shown += s)
        ..add(long)
        ..flush();
      expect(shown, long);
    });
  });

  test('an answer always ends, however few letters are left for the last step', () {
    // Seen on a phone (3.3.0): it stood still inside the last sentence and the stop button stayed.
    fakeAsync((clock) {
      for (var last = 0; last < 60; last++) {
        final text = '${'Lotus Corner is 900 m away and open until 22:00. ' * 4}(012345 ${'0' * last}';
        var shown = '', done = false;
        final pump = ChunkPump(onFlush: (s) => shown += s)..add(text);
        pump.finish().then((_) => done = true);
        clock.elapse(const Duration(seconds: 2));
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
