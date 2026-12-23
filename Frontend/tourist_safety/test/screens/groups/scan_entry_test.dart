import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/app/routes.dart';
import 'package:tourist_safety/app/theme/app_theme.dart';
import 'package:tourist_safety/core/net/connectivity_service.dart';
import 'package:tourist_safety/features/chat/ui/conversations_screen.dart';
import 'package:tourist_safety/features/groups/group_invite.dart';
import 'package:tourist_safety/features/groups/ui/invite_card.dart';
import 'package:tourist_safety/models/group_model.dart';
import 'package:tourist_safety/providers/sse_providers.dart';
import 'package:tourist_safety/screens/groups/join_group_screen.dart';

import '../../features/chat/ui/fake_chat_view.dart';

Widget app(Widget home) => ProviderScope(
  overrides: [netStateProvider.overrideWith((ref) => Stream.value(NetState.initial))],
  child: MaterialApp.router(
    theme: buildTheme(Brightness.light),
    routerConfig: GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => home),
        GoRoute(path: Routes.scan, builder: (_, _) => const Scaffold(body: Text('camera'))),
        GoRoute(path: Routes.groups, builder: (_, _) => const Scaffold(body: Text('groups'))),
        GoRoute(path: '/groups/:id', builder: (_, s) => Scaffold(body: Text('group ${s.pathParameters['id']}'))),
      ],
    ),
  ),
);

void main() {
  testWidgets('scan or join in Messages opens the camera', (t) async {
    await t.pumpWidget(app(ConversationsScreen(view: FakeChatView(), onOpen: (_) {})));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Scan or join'));
    await t.pumpAndSettle();
    expect(find.text('camera'), findsOneWidget);
  });

  test('an invite is found in a link, inside a whole message, or as a bare code', () {
    expect(GroupInvite.tokenFrom(GroupInvite.link('aB3dE5gH7jK9')), 'aB3dE5gH7jK9');
    expect(GroupInvite.tokenFrom('Join "Hill trip" on Saarthi: saarthi://join?invite_token=aB3dE5gH7jK9.'), 'aB3dE5gH7jK9');
    expect(GroupInvite.tokenFrom(' aB3dE5gH7jK9\n'), 'aB3dE5gH7jK9');
    for (final other in ['', 'hello there', 'upi://pay?pa=a@b', 'https://example.org/x', 'short', 'invite_token=']) {
      expect(GroupInvite.tokenFrom(other), isNull, reason: other);
    }
  });

  testWidgets('without an invite the join page offers the camera and pasting; a pasted message joins', (t) async {
    String? used;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method != 'Clipboard.getData') return null;
      return {'text': 'Join "Hill trip" on Saarthi: saarthi://join?invite_token=aB3dE5gH7jK9'};
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await t.pumpWidget(
      app(
        JoinGroupScreen(
          inviteToken: null,
          accept: (token) async {
            used = token;
            return {'success': true, 'group_id': 'g-7', 'group_name': 'Hill trip'};
          },
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.textContaining('not valid'), findsNothing);
    expect(find.text('Scan a code'), findsOneWidget);
    await t.tap(find.text('Paste a link'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'hello there');
    await t.tap(find.text('Join group'));
    await t.pumpAndSettle();
    expect(find.text('That is not an invite. Copy the whole link and try again.'), findsOneWidget);
    await t.tap(find.byTooltip('Paste'));
    await t.pumpAndSettle();
    await t.tap(find.text('Join group'));
    await t.pumpAndSettle();
    expect(used, 'aB3dE5gH7jK9');
    expect(find.text('group g-7'), findsOneWidget);
  });

  testWidgets('the invite card says who joined and shows the next code', (t) async {
    GroupMemberModel member(String id, String name) =>
        GroupMemberModel(touristId: id, name: name, role: 'MEMBER', joinedAt: 1, isMe: false);
    final codes = ['firstcode001', 'secondcode02'];
    var made = 0;
    var now = [member('a', 'Asha Rao')];
    List<GroupMemberModel>? told;
    await t.pumpWidget(
      app(
        Scaffold(
          body: InviteCard(
            groupName: 'Hill trip',
            known: now,
            create: () async => codes[made++],
            members: () async => now,
            onJoined: (m) => told = m,
          ),
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('firstcode001')), findsOneWidget);
    now = [...now, member('b', 'Ravi Kumar')];
    await t.pump(const Duration(seconds: 4));
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Ravi joined'), findsOneWidget);
    expect(find.byKey(const ValueKey('secondcode02')), findsOneWidget);
    expect(told, hasLength(2));
    await t.pumpWidget(const SizedBox());
  });
}
