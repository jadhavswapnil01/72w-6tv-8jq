import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/chat/data/chat_models.dart';
import 'package:tourist_safety/features/chat/ui/widgets/voice_bubble.dart';
import 'package:tourist_safety/features/chat/voice/voice_player.dart';

const note = ChatMessage(
  id: 'v-1',
  conversationId: 'g-1',
  senderId: 'ravi',
  kind: ChatKind.voice,
  mediaId: 'm',
  durationMs: 72400,
  waveform: 'AAECAwQFBgcICQ',
  origin: ChatOrigin.online,
  createdAt: 1,
  state: DeliveryState.received,
);

Future<void> pump(
  WidgetTester t, {
  VoicePlayback? playback,
  bool unavailable = false,
  VoidCallback? onToggle,
}) => t.pumpWidget(
  MaterialApp(
    home: Scaffold(
      body: Center(
        child: VoiceBubble(
          message: note,
          playback: playback,
          unavailable: unavailable,
          onToggle: onToggle ?? () {},
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('shows its length and a play button screen readers can name', (
    t,
  ) async {
    final handle = t.ensureSemantics();
    await pump(t);
    expect(find.text('1:12'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Play voice message, 1 minute 12 seconds'),
      findsOneWidget,
    );
    handle.dispose();
  });

  testWidgets(
    'while playing: time so far and a pause button; tapping it toggles',
    (t) async {
      var taps = 0;
      await pump(
        t,
        playback: const VoicePlayback(
          'v-1',
          playing: true,
          position: Duration(seconds: 5),
        ),
        onToggle: () => taps++,
      );
      expect(find.text('0:05'), findsOneWidget);
      expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
      await t.tap(find.byIcon(Icons.pause_rounded));
      expect(taps, 1);
    },
  );

  testWidgets('a note that could not be fetched says so', (t) async {
    await pump(t, unavailable: true);
    expect(find.text('Not available offline'), findsOneWidget);
  });

  test('clock and spoken length', () {
    expect(voiceClock(const Duration(seconds: 9)), '0:09');
    expect(voiceClock(const Duration(minutes: 2)), '2:00');
    expect(spokenLength(const Duration(seconds: 1)), '1 second');
    expect(spokenLength(const Duration(seconds: 60)), '1 minute');
  });
}
