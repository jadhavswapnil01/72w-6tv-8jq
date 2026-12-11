import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/app/theme/app_theme.dart';
import 'package:tourist_safety/features/chat/data/chat_models.dart';
import 'package:tourist_safety/features/chat/ui/messages_section.dart';

import 'fake_chat_view.dart';

ChatConversation conv(
  String id,
  String title,
  int at, {
  int unread = 0,
  String? last,
  bool direct = false,
}) => ChatConversation(
  id: id,
  kind: direct ? ConversationKind.direct : ConversationKind.group,
  title: title,
  groupId: direct ? null : id,
  unread: unread,
  updatedAt: at,
  lastMessage: last == null
      ? null
      : ChatMessage(
          id: 'm$id',
          conversationId: id,
          senderId: 'ravi',
          senderName: 'Ravi',
          kind: ChatKind.text,
          body: last,
          origin: ChatOrigin.online,
          createdAt: at,
          state: DeliveryState.received,
        ),
);

Future<void> pump(
  WidgetTester t,
  FakeChatView view, {
  List<String>? opened,
  VoidCallback? seeAll,
}) => t.pumpWidget(
  MaterialApp(
    theme: buildTheme(Brightness.dark),
    home: Scaffold(
      body: ListView(
        children: [
          RecentChats(
            view: view,
            onOpen: opened?.add ?? (_) {},
            onSeeAll: seeAll ?? () {},
            now: () => DateTime(2026, 12, 3, 12),
          ),
        ],
      ),
    ),
  ),
);

void main() {
  testWidgets('takes no room before there is any conversation', (t) async {
    await pump(
      t,
      FakeChatView(conversations: [conv('d-1', 'Asha', 5, direct: true)]),
    );
    await t.pumpAndSettle();
    expect(find.text('Recent chats'), findsNothing);
    expect(t.getSize(find.byType(RecentChats, skipOffstage: false)).height, 0);
  });

  testWidgets(
    'the latest conversations, newest first, at most three, and opens one',
    (t) async {
      final opened = <String>[];
      await pump(
        t,
        FakeChatView(
          conversations: [
            conv('a', 'Goa trip', 10, last: 'Bus at 6'),
            conv('b', 'Asha', 50, last: 'See you', direct: true, unread: 2),
            conv('c', 'Trek', 40, last: 'Start 5am'),
            conv('d', 'Beach', 5, last: 'Sunset'),
            conv('e', 'Fort', 30, last: 'Tickets'),
          ],
        ),
        opened: opened,
      );
      await t.pumpAndSettle();
      expect(find.text('Recent chats'), findsOneWidget);
      final shown = [
        for (final name in ['Asha', 'Trek', 'Fort', 'Goa trip', 'Beach'])
          if (find.text(name).evaluate().isNotEmpty) name,
      ];
      expect(shown, ['Asha', 'Trek', 'Fort']);
      expect(
        t.getTopLeft(find.text('Asha')).dy,
        lessThan(t.getTopLeft(find.text('Trek')).dy),
      );
      expect(find.text('2'), findsOneWidget, reason: 'unread counted');
      await t.tap(find.text('Trek'));
      expect(opened, ['c']);
    },
  );

  testWidgets('See all opens Messages', (t) async {
    var seen = 0;
    await pump(
      t,
      FakeChatView(
        conversations: [conv('a', 'Goa trip', 10, last: 'Bus at 6')],
      ),
      seeAll: () => seen++,
    );
    await t.pumpAndSettle();
    await t.tap(find.text('See all'));
    expect(seen, 1);
  });
}
