import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/app/theme/app_theme.dart';
import 'package:tourist_safety/features/chat/transport/chat_transport_selector.dart';
import 'package:tourist_safety/features/chat/ui/widgets/chat_composer.dart';
import 'package:tourist_safety/features/chat/voice/voice_recorder.dart';

/// Only the microphone answer matters here; recording itself is never reached.
class MicOnly implements VoiceRecorder {
  MicOnly(this.answer);
  final MicAccess answer;
  @override
  Future<MicAccess> access() async => answer;
  @override
  Future<void> dispose() async {}
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName}');
}

Future<void> tapMic(WidgetTester t, MicAccess answer) async {
  await t.pumpWidget(
    MaterialApp(
      theme: buildTheme(Brightness.dark),
      home: Scaffold(
        body: ChatComposer(
          controller: TextEditingController(),
          focus: FocusNode(),
          hint: 'Message',
          route: () => ChatRoute.internet,
          onSend: () {},
          onVoice: (_) {},
          recorder: () => MicOnly(answer),
        ),
      ),
    ),
  );
  await t.tap(find.byTooltip('Record a voice message'));
  await t.pump();
  await t.pump(const Duration(milliseconds: 750)); // the snack bar slides in
}

void main() {
  testWidgets('said no once: the next tap asks again, so no trip to Settings', (
    t,
  ) async {
    await tapMic(t, MicAccess.denied);
    expect(find.text('Voice messages need the microphone.'), findsOneWidget);
    expect(find.text('Open settings'), findsNothing);
  });

  testWidgets('Android no longer asks: the way on is Settings', (t) async {
    await tapMic(t, MicAccess.blocked);
    expect(
      find.text('Allow the microphone in Settings to send voice messages.'),
      findsOneWidget,
    );
    expect(find.text('Open settings'), findsOneWidget);
  });
}
