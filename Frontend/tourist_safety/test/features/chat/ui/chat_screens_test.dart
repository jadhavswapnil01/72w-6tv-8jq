import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skeletonizer/skeletonizer.dart';
import 'package:tourist_safety/app/nav/drop_focus_on_push.dart';
import 'package:tourist_safety/app/theme/app_theme.dart';
import 'package:tourist_safety/core/net/connectivity_service.dart';
import 'package:tourist_safety/features/chat/data/chat_models.dart';
import 'package:tourist_safety/features/chat/mentions.dart';
import 'package:tourist_safety/features/chat/transport/chat_transport_selector.dart';
import 'package:tourist_safety/features/chat/ui/chat_screen.dart';
import 'package:tourist_safety/features/chat/ui/conversations_screen.dart';
import 'package:tourist_safety/features/people/person_avatar.dart';
import 'package:tourist_safety/providers/sse_providers.dart';

import 'fake_chat_view.dart';

final now = DateTime(2026, 12, 3, 18, 30);
int at(int day, int hour) =>
    DateTime(2026, 12, day, hour).millisecondsSinceEpoch;

ChatMessage text(
  String id,
  String from,
  String body,
  int time, {
  String? name,
  DeliveryState state = DeliveryState.received,
  ChatKind kind = ChatKind.text,
  ChatOrigin origin = ChatOrigin.online,
}) => ChatMessage(
  id: id,
  conversationId: 'g-1',
  senderId: from,
  senderName: name,
  kind: kind,
  body: body,
  origin: origin,
  createdAt: time,
  state: state,
);

const goa = ChatConversation(
  id: 'g-1',
  kind: ConversationKind.group,
  title: 'Goa trip',
  groupId: 'g-1',
  unread: 2,
  updatedAt: 9,
);

final skeleton = find.byWidgetPredicate((w) => w is Skeletonizer);

Widget host(Widget child) => ProviderScope(
  overrides: [
    netStateProvider.overrideWith((ref) => Stream.value(NetState.initial)),
  ],
  child: MaterialApp(
    navigatorObservers: [DropFocusOnPush()],
    theme: buildTheme(Brightness.dark),
    home: child,
  ),
);

void main() {
  group('conversations', () {
    testWidgets(
      'each shows what was said last, when, and how many are unread',
      (t) async {
        final opened = <String>[];
        final view = FakeChatView(
          conversations: [
            ChatConversation(
              id: 'g-1',
              kind: ConversationKind.group,
              title: 'Goa trip',
              groupId: 'g-1',
              unread: 2,
              updatedAt: at(3, 9),
              lastMessage: text(
                'a',
                'ravi',
                'Bus at 6',
                at(3, 9),
                name: 'Ravi',
              ),
            ),
            ChatConversation(
              id: 'dm-1',
              kind: ConversationKind.direct,
              title: 'Asha',
              peerId: 'asha',
              updatedAt: at(2, 9),
              lastMessage: text(
                'b',
                'me',
                'ok',
                at(2, 9),
                state: DeliveryState.sent,
              ),
            ),
          ],
        );
        await t.pumpWidget(
          host(
            ConversationsScreen(view: view, now: () => now, onOpen: opened.add),
          ),
        );
        await t.pumpAndSettle();
        expect(find.text('Goa trip'), findsOneWidget);
        expect(find.text('Ravi: Bus at 6'), findsOneWidget);
        expect(find.text('09:00'), findsOneWidget);
        expect(find.text('2'), findsOneWidget);
        expect(find.text('You: ok'), findsOneWidget);
        expect(find.text('Yesterday'), findsOneWidget);
        await t.tap(find.text('Goa trip'));
        expect(opened, ['g-1']);
      },
    );

    testWidgets(
      'the list follows the theme when it switches between light and dark',
      (t) async {
        final view = FakeChatView(conversations: [goa]);
        final screen = ConversationsScreen(
          view: view,
          now: () => now,
          onOpen: (_) {},
        );
        Widget app(Brightness b) => ProviderScope(
          overrides: [
            netStateProvider.overrideWith(
              (ref) => Stream.value(NetState.initial),
            ),
          ],
          child: MaterialApp(
            theme: buildTheme(Brightness.light),
            darkTheme: buildTheme(Brightness.dark),
            themeMode: b == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
            home: screen,
          ),
        );
        Color painted() {
          final scaffold = t.widget<Scaffold>(find.byType(Scaffold).first);
          return scaffold.backgroundColor ??
              Theme.of(
                t.element(find.byType(Scaffold).first),
              ).scaffoldBackgroundColor;
        }

        await t.pumpWidget(app(Brightness.light));
        await t.pumpAndSettle();
        expect(painted(), buildTheme(Brightness.light).scaffoldBackgroundColor);
        await t.pumpWidget(
          app(Brightness.dark),
        ); // the same screen, still on screen, as the user switches
        await t.pumpAndSettle();
        expect(painted(), buildTheme(Brightness.dark).scaffoldBackgroundColor);
      },
    );

    testWidgets(
      'Saarthi writing an answer shows in place of the last message',
      (t) async {
        final view = FakeChatView(conversations: [goa])..answering = {'g-1'};
        await t.pumpWidget(
          host(ConversationsScreen(view: view, now: () => now, onOpen: (_) {})),
        );
        await t.pumpAndSettle();
        expect(find.text('Saarthi is writing'), findsOneWidget);
      },
    );

    testWidgets(
      'a direct chat opened but never written in stays out of the list',
      (t) async {
        const empty = ChatConversation(
          id: 'dm-2',
          kind: ConversationKind.direct,
          title: 'Avishkar',
          peerId: 'av',
          updatedAt: 99,
        );
        await t.pumpWidget(
          host(
            ConversationsScreen(
              view: FakeChatView(conversations: [empty, goa]),
              now: () => now,
              onOpen: (_) {},
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(find.text('Avishkar'), findsNothing);
        expect(
          find.text('Goa trip'),
          findsOneWidget,
          reason: 'an empty group chat still shows: the group is there',
        );
      },
    );

    testWidgets(
      'while the list loads, placeholders show, not the empty message',
      (t) async {
        await t.pumpWidget(
          host(
            ConversationsScreen(
              view: FakeChatView()..loading = true,
              now: () => now,
              onOpen: (_) {},
            ),
          ),
        );
        await t.pump(const Duration(milliseconds: 200));
        expect(skeleton, findsOneWidget);
        expect(find.text('No conversations yet'), findsNothing);
      },
    );

    group('finding a chat', () {
      final three = [
        ChatConversation(
          id: 'g-1',
          kind: ConversationKind.group,
          title: 'Goa trip',
          groupId: 'g-1',
          unread: 2,
          updatedAt: at(3, 9),
          lastMessage: text('a', 'ravi', 'Bus at 6', at(3, 9), name: 'Ravi'),
        ),
        ChatConversation(
          id: 'g-2',
          kind: ConversationKind.group,
          title: 'Jaipur walk',
          groupId: 'g-2',
          updatedAt: at(3, 8),
          lastMessage: text(
            'c',
            'me',
            'See you at the fort',
            at(3, 8),
            state: DeliveryState.sent,
          ),
        ),
        ChatConversation(
          id: 'dm-1',
          kind: ConversationKind.direct,
          title: 'Asha',
          peerId: 'asha',
          updatedAt: at(2, 9),
          lastMessage: text('b', 'asha', 'ok', at(2, 9), name: 'Asha'),
        ),
      ];
      Future<void> list(WidgetTester t) async {
        await t.pumpWidget(
          host(
            ConversationsScreen(
              view: FakeChatView(conversations: three),
              now: () => now,
              onOpen: (_) {},
            ),
          ),
        );
        await t.pumpAndSettle();
      }

      List<String> shown() => [
        for (final title in ['Goa trip', 'Jaipur walk', 'Asha'])
          if (find.text(title).evaluate().isNotEmpty) title,
      ];

      testWidgets('search finds a chat by its name or by what was said', (
        t,
      ) async {
        await list(t);
        await t.enterText(find.byType(TextField), 'fort');
        await t.pumpAndSettle();
        expect(shown(), ['Jaipur walk']);
        await t.enterText(find.byType(TextField), 'ASHA');
        await t.pumpAndSettle();
        expect(shown(), ['Asha']);
      });

      testWidgets(
        'Unread, Groups and People narrow the list; All brings it back',
        (t) async {
          await list(t);
          await t.tap(find.text('Unread'));
          await t.pumpAndSettle();
          expect(shown(), ['Goa trip']);
          await t.tap(find.text('Groups'));
          await t.pumpAndSettle();
          expect(shown(), ['Goa trip', 'Jaipur walk']);
          await t.tap(find.text('People'));
          await t.pumpAndSettle();
          expect(shown(), ['Asha']);
          await t.tap(find.text('All'));
          await t.pumpAndSettle();
          expect(shown(), ['Goa trip', 'Jaipur walk', 'Asha']);
        },
      );

      testWidgets('nothing matching: says so, with a way back', (t) async {
        await list(t);
        await t.enterText(find.byType(TextField), 'zzz');
        await t.pumpAndSettle();
        expect(shown(), isEmpty);
        expect(find.text('No chats or messages match "zzz"'), findsOneWidget);
        await t.tap(find.text('Clear search'));
        await t.pumpAndSettle();
        expect(shown(), hasLength(3));
      });

      group('older messages', () {
        final older = {
          'g-1': [
            text(
              'old',
              'ravi',
              'Meet at the Fort gate at six',
              at(1, 9),
              name: 'Ravi',
            ),
          ],
          'gone': [
            ChatMessage(
              id: 'lost',
              conversationId: 'gone',
              senderId: 'x',
              kind: ChatKind.text,
              body: 'fort from a chat no longer here',
              origin: ChatOrigin.online,
              createdAt: at(1, 8),
              state: DeliveryState.received,
            ),
          ],
        };
        Future<List<String>> search(
          WidgetTester t,
          String q, {
          List<String>? opened,
        }) async {
          await t.pumpWidget(
            host(
              ConversationsScreen(
                view: FakeChatView(conversations: three, messages: older),
                now: () => now,
                onOpen: (opened ?? <String>[]).add,
              ),
            ),
          );
          await t.pumpAndSettle();
          await t.enterText(find.byType(TextField), q);
          await t.pumpAndSettle();
          return opened ?? const [];
        }

        testWidgets(
          'search finds them too, under the chats, and a tap opens that chat',
          (t) async {
            final opened = <String>[];
            await search(t, 'fort', opened: opened);
            expect(
              find.text('Chats'),
              findsOneWidget,
              reason: 'the chats that match, named as such',
            );
            expect(
              find.byKey(const ValueKey('conversation-g-2')),
              findsOneWidget,
            );
            final hit = find.byKey(const ValueKey('hit-old'));
            expect(hit, findsOneWidget);
            expect(
              find.descendant(of: hit, matching: find.text('Goa trip')),
              findsOneWidget,
              reason: 'which chat',
            );
            expect(
              find.byKey(const ValueKey('hit-lost')),
              findsNothing,
              reason: 'only chats in the list',
            );
            expect(
              t.getRect(hit).top,
              greaterThan(
                t
                    .getRect(find.byKey(const ValueKey('conversation-g-2')))
                    .bottom,
              ),
              reason: 'messages come after the chats',
            );
            await t.tap(hit);
            expect(opened, ['g-1']);
          },
        );

        testWidgets('who said it, and the words searched for stand out', (
          t,
        ) async {
          await search(t, 'fort');
          final rich = t
              .widgetList<RichText>(
                find.descendant(
                  of: find.byKey(const ValueKey('hit-old')),
                  matching: find.byType(RichText),
                ),
              )
              .firstWhere((r) => r.text.toPlainText().contains('Fort'));
          expect(rich.text.toPlainText(), 'Ravi: Meet at the Fort gate at six');
          final bold = <String>[];
          rich.text.visitChildren((span) {
            if (span is TextSpan &&
                span.text != null &&
                (span.style?.fontWeight?.value ?? 400) >= 700)
              bold.add(span.text!);
            return true;
          });
          expect(bold, contains('Fort'));
          expect(bold, isNot(contains('Meet at the ')));
        });

        testWidgets('a filter applies to them as to the chats', (t) async {
          await search(t, 'fort');
          await t.tap(find.text('People'));
          await t.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('hit-old')),
            findsNothing,
            reason: 'Goa trip is a group',
          );
        });

        testWidgets(
          'a message match alone still shows, with no empty chats heading',
          (t) async {
            await search(t, 'gate');
            expect(find.byKey(const ValueKey('hit-old')), findsOneWidget);
            expect(find.text('Chats'), findsNothing);
            expect(find.textContaining('No chats'), findsNothing);
          },
        );
      });

      testWidgets('each chat is a card of its own, apart from the next', (
        t,
      ) async {
        await list(t);
        final a = t.getRect(find.byKey(const ValueKey('conversation-g-1')));
        final b = t.getRect(find.byKey(const ValueKey('conversation-g-2')));
        expect(b.top - a.bottom, greaterThanOrEqualTo(6));
      });
    });

    testWidgets('with none yet, it says how conversations start', (t) async {
      await t.pumpWidget(
        host(
          ConversationsScreen(
            view: FakeChatView(),
            now: () => now,
            onOpen: (_) {},
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('No conversations yet'), findsOneWidget);
      expect(find.text('New group'), findsWidgets);
      expect(find.text('Join a group'), findsWidgets);
    });
  });

  group('a conversation', () {
    Future<FakeChatView> open(
      WidgetTester t,
      List<ChatMessage> list, {
      bool startWriting = false,
      List<ChatPerson> people = const [],
      ChatConversation conversation = goa,
      ValueChanged<String>? onOpenGroup,
    }) async {
      final view = FakeChatView(
        conversations: [conversation],
        messages: {conversation.id: list},
      )..people = people;
      await t.pumpWidget(
        host(
          ChatScreen(
            conversationId: conversation.id,
            view: view,
            now: () => now,
            startWriting: startWriting,
            onOpenGroup: onOpenGroup,
          ),
        ),
      );
      await t.pumpAndSettle();
      return view;
    }

    bool focused(WidgetTester t) =>
        t.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus;

    testWidgets(
      'messages under day headers, named in a group, Saarthi answers marked',
      (t) async {
        await open(t, [
          text('1', 'ravi', 'Where do we meet?', at(2, 20), name: 'Ravi'),
          text('2', 'me', 'At the gate', at(3, 9), state: DeliveryState.sent),
          text(
            '3',
            'saarthi',
            'The gate opens at 9.',
            at(3, 9) + 1000,
            kind: ChatKind.ai,
          ),
          text(
            '4',
            'asha',
            'Bus 12 goes there.',
            at(3, 10),
            name: 'Asha',
            kind: ChatKind.ai,
            origin: ChatOrigin.localAi,
          ),
        ]);
        expect(find.text('Goa trip'), findsOneWidget);
        expect(find.text('Yesterday'), findsOneWidget);
        expect(find.text('Today'), findsOneWidget);
        expect(find.text('Ravi'), findsOneWidget);
        expect(find.text('Saarthi'), findsWidgets);
        expect(find.text("Saarthi, on Asha's phone"), findsOneWidget);
      },
    );

    Finder avatarOf(String id) =>
        find.byWidgetPredicate((w) => w is PersonAvatar && w.id == id);

    testWidgets(
      'a direct chat shows who it is with, with their photo, at the top',
      (t) async {
        await open(
          t,
          [text('1', 'asha', 'Hi', at(3, 9), name: 'Asha')],
          conversation: const ChatConversation(
            id: 'dm-1',
            kind: ConversationKind.direct,
            title: 'Asha Kumar',
            peerId: 'asha',
            updatedAt: 9,
          ),
        );
        expect(find.text('Asha Kumar'), findsOneWidget);
        expect(
          avatarOf('asha'),
          findsOneWidget,
          reason:
              'in the top bar; no photo beside each message in a direct chat',
        );
      },
    );

    testWidgets(
      'in a group, a run of messages from one person ends with their photo',
      (t) async {
        await open(t, [
          text('1', 'ravi', 'Where do we meet?', at(3, 9), name: 'Ravi'),
          text('2', 'ravi', 'I am at the gate', at(3, 9) + 1000, name: 'Ravi'),
          text('3', 'asha', 'Coming', at(3, 9) + 2000, name: 'Asha'),
          text('4', 'me', 'Me too', at(3, 9) + 3000, state: DeliveryState.sent),
        ]);
        expect(avatarOf('ravi'), findsOneWidget);
        expect(avatarOf('asha'), findsOneWidget);
        expect(avatarOf('me'), findsNothing);
        // Beside the last of Ravi's two, not the first.
        final photo = t.getCenter(avatarOf('ravi')).dy;
        expect(
          (photo - t.getCenter(find.text('I am at the gate')).dy).abs(),
          lessThan(
            (photo - t.getCenter(find.text('Where do we meet?')).dy).abs(),
          ),
        );
      },
    );

    testWidgets(
      'typing and sending sends the trimmed text and clears the field',
      (t) async {
        final view = await open(t, [
          text('1', 'ravi', 'hi', at(3, 9), name: 'Ravi'),
        ]);
        await t.enterText(find.byType(TextField), '  on my way  ');
        await t.pumpAndSettle(); // the mic turns into a send button
        await t.tap(find.byTooltip('Send'));
        await t.pump();
        expect(view.sent.single.body, 'on my way');
        expect(find.text('  on my way  '), findsNothing);
      },
    );

    testWidgets('a message that could not be sent offers to try again', (
      t,
    ) async {
      final view = await open(t, [
        text('1', 'me', 'hello', at(3, 9), state: DeliveryState.failed),
      ]);
      await t.tap(find.text('Not sent. Tap to try again'));
      expect(view.retried, ['1']);
    });

    testWidgets(
      'on screen it counts as read, and stops when the screen closes',
      (t) async {
        final view = await open(t, [
          text('1', 'ravi', 'hi', at(3, 9), name: 'Ravi'),
        ]);
        expect(view.openedLog.first, 'g-1');
        await t.pumpWidget(host(const SizedBox()));
        expect(view.openedLog.last, isNull);
      },
    );

    testWidgets('a group header lists who is in it, and opens the group', (
      t,
    ) async {
      final opened = <String>[];
      await open(
        t,
        [text('1', 'ravi', 'hi', at(3, 9), name: 'Ravi')],
        people: const [
          ChatPerson(id: 'r', name: 'Ravi'),
          ChatPerson(id: 'a', name: 'Asha'),
        ],
        onOpenGroup: opened.add,
      );
      expect(find.text('Ravi, Asha, You'), findsOneWidget);
      await t.tap(find.text('Goa trip'));
      await t.pumpAndSettle();
      expect(opened, ['g-1']);
    });

    testWidgets('a group with no one else in it yet says so', (t) async {
      await open(t, [text('1', 'me', 'hi', at(3, 9))], people: const []);
      expect(find.text('Only you'), findsOneWidget);
    });

    testWidgets(
      'the Saarthi button beside the field starts a question to Saarthi',
      (t) async {
        await open(t, [text('1', 'ravi', 'hi', at(3, 9), name: 'Ravi')]);
        await t.tap(find.byTooltip('Ask Saarthi'));
        await t.pumpAndSettle();
        final field = t.widget<TextField>(find.byType(TextField));
        expect(field.controller!.text, '@${mentionMark}saarthi ');
        expect(field.focusNode!.hasFocus, isTrue);
      },
    );

    testWidgets(
      'a run from one person sits close together; the next person starts apart',
      (t) async {
        await open(t, [
          text('1', 'ravi', 'Bus at 6', at(3, 9), name: 'Ravi'),
          text('2', 'ravi', 'Gate 2', at(3, 9) + 60000, name: 'Ravi'),
          text('3', 'asha', 'ok', at(3, 9) + 120000, name: 'Asha'),
        ]);
        final one = t.getRect(find.text('Bus at 6'));
        final two = t.getRect(find.text('Gate 2'));
        final three = t.getRect(find.text('ok'));
        expect(two.top - one.bottom, lessThan(three.top - two.bottom));
      },
    );

    testWidgets(
      'with no internet the header says messages go to members nearby',
      (t) async {
        final view = await open(t, [
          text('1', 'ravi', 'hi', at(3, 9), name: 'Ravi'),
        ]);
        view.setRoute(ChatRoute.mesh);
        await t.pumpAndSettle();
        expect(find.text('Nearby'), findsOneWidget);
        expect(find.text('Offline'), findsNothing);
      },
    );

    group('@mentions', () {
      const dm = ChatConversation(
        id: 'dm-1',
        kind: ConversationKind.direct,
        title: 'Asha Kumar',
        peerId: 'asha',
        updatedAt: 9,
      );
      final panel = find.byKey(const ValueKey('mention-suggestions'));
      Finder inPanel(String name) =>
          find.descendant(of: panel, matching: find.text(name));
      String typed(WidgetTester t) =>
          t.widget<TextField>(find.byType(TextField)).controller!.text;
      const people = [
        ChatPerson(id: 'r', name: 'Ravi Kumar'),
        ChatPerson(id: 'a', name: 'Asha'),
      ];

      testWidgets(
        '@ suggests Saarthi and the members; more letters narrow it; a tap puts the name in',
        (t) async {
          await open(t, [
            text('1', 'ravi', 'hi', at(3, 9), name: 'Ravi'),
          ], people: people);
          await t.enterText(find.byType(TextField), 'hi @');
          await t.pumpAndSettle();
          expect(inPanel('Saarthi'), findsOneWidget);
          expect(inPanel('Ravi Kumar'), findsOneWidget);
          expect(inPanel('Asha'), findsOneWidget);

          await t.enterText(find.byType(TextField), 'hi @as');
          await t.pumpAndSettle();
          expect(inPanel('Asha'), findsOneWidget);
          expect(inPanel('Ravi Kumar'), findsNothing);
          expect(inPanel('Saarthi'), findsNothing);

          await t.tap(inPanel('Asha'));
          await t.pumpAndSettle();
          expect(typed(t), 'hi @\u2060Asha ');
          expect(panel, findsNothing, reason: 'the mention is finished');
        },
      );

      testWidgets('Saarthi is chosen as @saarthi, which asks it', (t) async {
        await open(t, [], people: people);
        await t.enterText(find.byType(TextField), '@sa');
        await t.pumpAndSettle();
        await t.tap(inPanel('Saarthi'));
        await t.pumpAndSettle();
        expect(typed(t), '@\u2060saarthi ');
      });

      testWidgets('in a chat with one person, @ suggests only Saarthi', (
        t,
      ) async {
        await open(
          t,
          [],
          people: const [ChatPerson(id: 'asha', name: 'Asha Kumar')],
          conversation: dm,
        );
        await t.enterText(find.byType(TextField), '@');
        await t.pumpAndSettle();
        expect(inPanel('Saarthi'), findsOneWidget);
        expect(inPanel('Asha Kumar'), findsNothing);
      });

      testWidgets(
        'a chosen mention stands out in the field; one typed out does not',
        (t) async {
          await open(t, [], people: people);
          await t.enterText(find.byType(TextField), '@sa');
          await t.pumpAndSettle();
          await t.tap(inPanel('Saarthi'));
          await t.pumpAndSettle();
          await t.enterText(find.byType(TextField), '${typed(t)}and @Asha');
          await t.pump();
          final field = t.widget<TextField>(find.byType(TextField));
          final span = field.controller!.buildTextSpan(
            context: t.element(find.byType(TextField)),
            style: const TextStyle(),
            withComposing: false,
          );
          final styled = <String, FontWeight?>{};
          span.visitChildren((s) {
            if (s is TextSpan && s.text != null)
              styled[s.text!] = s.style?.fontWeight;
            return true;
          });
          expect(styled['@\u2060saarthi'], FontWeight.w700);
          expect(
            styled.entries.where((e) => e.key.contains('@Asha')).single.value,
            isNot(FontWeight.w700),
          );
        },
      );

      testWidgets('nothing matching, nothing shown', (t) async {
        await open(t, [
          text('1', 'ravi', 'hi', at(3, 9), name: 'Ravi'),
        ], people: people);
        await t.enterText(find.byType(TextField), 'mail me@x');
        await t.pumpAndSettle();
        expect(panel, findsNothing);
        await t.enterText(find.byType(TextField), '@zz');
        await t.pumpAndSettle();
        expect(panel, findsNothing);
      });

      testWidgets('mentions in messages stand out', (t) async {
        await open(t, [
          text(
            '1',
            'ravi',
            '@\u2060saarthi when does @\u2060Asha arrive?',
            at(3, 9),
            name: 'Ravi',
          ),
        ], people: people);
        final rich = t.widget<RichText>(
          find.byWidgetPredicate(
            (w) =>
                w is RichText &&
                w.text.toPlainText() ==
                    '@\u2060saarthi when does @\u2060Asha arrive?',
          ),
        );
        final weights = <String, FontWeight?>{};
        rich.text.visitChildren((span) {
          if (span is TextSpan && span.text != null)
            weights[span.text!] = span.style?.fontWeight;
          return true;
        });
        expect(weights['@\u2060saarthi'], FontWeight.w700);
        expect(weights['@\u2060Asha'], FontWeight.w700);
        expect(weights[' when does '], isNot(FontWeight.w700));
      });
    });

    testWidgets(
      'while messages load, placeholders show, and the keyboard waits',
      (t) async {
        final view = FakeChatView(conversations: [goa])..loading = true;
        await t.pumpWidget(
          host(ChatScreen(conversationId: 'g-1', view: view, now: () => now)),
        );
        await t.pump(const Duration(milliseconds: 400));
        expect(skeleton, findsOneWidget);
        expect(
          focused(t),
          isFalse,
          reason: 'not yet known whether the conversation is empty',
        );
      },
    );

    testWidgets(
      'a screen opened over the conversation and closed again leaves the keyboard down',
      (t) async {
        await open(t, [text('1', 'ravi', 'hi', at(3, 9), name: 'Ravi')]);
        await t.enterText(
          find.byType(TextField),
          '',
        ); // no draft left by another test
        await t.pumpAndSettle();
        expect(focused(t), isTrue);
        final nav = t.state<NavigatorState>(find.byType(Navigator));
        nav.push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('Group')),
          ),
        );
        await t.pumpAndSettle();
        nav.pop();
        await t.pumpAndSettle(const Duration(milliseconds: 400));
        expect(focused(t), isFalse);
      },
    );

    testWidgets(
      'with a message half written, closing a screen over it brings the keyboard back',
      (t) async {
        await open(t, [text('1', 'ravi', 'hi', at(3, 9), name: 'Ravi')]);
        await t.enterText(find.byType(TextField), 'see you at');
        final nav = t.state<NavigatorState>(find.byType(Navigator));
        nav.push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('Group')),
          ),
        );
        await t.pumpAndSettle();
        nav.pop();
        await t.pumpAndSettle();
        expect(focused(t), isTrue);
        await t.enterText(find.byType(TextField), '');
      },
    );

    testWidgets(
      'opened to read, the keyboard stays down; an empty conversation brings it up',
      (t) async {
        await open(t, [text('1', 'ravi', 'hi', at(3, 9), name: 'Ravi')]);
        expect(focused(t), isFalse);
        await t.pumpWidget(host(const SizedBox())); // closed
        await open(t, const []);
        await t.pumpAndSettle(const Duration(milliseconds: 400));
        expect(focused(t), isTrue);
      },
    );
  });
}
