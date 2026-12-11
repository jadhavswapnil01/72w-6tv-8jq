import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/features/chat/data/chat_models.dart';
import 'package:tourist_safety/features/chat/ui/widgets/message_bubble.dart';

void main() {
  testWidgets('bubble shows the Bluetooth-off line and Turn on', (t) async {
    const m = ChatMessage(
      id: 'w-1',
      conversationId: 'g-1',
      senderId: 'me',
      kind: ChatKind.text,
      body: 'hello',
      origin: ChatOrigin.online,
      createdAt: 1,
      state: DeliveryState.waiting,
    );
    WaitReasons.instance.set('w-1', WaitReason.bluetoothOff);
    addTearDown(() => WaitReasons.instance.set('w-1', null));
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(body: MessageBubble(message: m, meId: 'me', showName: false)),
      ),
    );
    expect(find.text('Waiting · Bluetooth is off'), findsOneWidget);
    expect(find.text('Turn on'), findsOneWidget);
    WaitReasons.instance.set('w-1', null);
    await t.pump();
    expect(find.text('Waiting for internet'), findsWidgets);
    expect(find.text('Turn on'), findsNothing);
  });
}
