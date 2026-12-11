import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/app/prompt_coordinator.dart';
import 'package:tourist_safety/app/theme/app_theme.dart';
import 'package:tourist_safety/features/chat/ui/chat_sections.dart';
import 'package:tourist_safety/features/chat/ui/chat_tab.dart';

class _Counter extends StatefulWidget {
  const _Counter(this.label);
  final String label;
  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int n = 0;
  @override
  Widget build(BuildContext context) => Center(
    child: TextButton(
      onPressed: () => setState(() => n++),
      child: Text('${widget.label} $n'),
    ),
  );
}

/// The tab queues its screen tours through the prompt coordinator, which waits for the first-content gate and
/// polls until the Chat tab shows. Each test opens the gate, then clears the queue and lets the last poll run out
/// so no timer outlives it.
void _testTab(String description, WidgetTesterCallback body) => testWidgets(description, (t) async {
  StartupGates.markContentReady();
  await body(t);
  PromptCoordinator.instance.reset();
  await t.pump(const Duration(seconds: 1));
});

void main() {
  late List<String> before;

  Future<void> pump(WidgetTester t) async {
    before = [];
    ChatSections.current.value = ChatSection.saarthi;
    addTearDown(() => ChatSections.current.value = ChatSection.saarthi);
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.dark),
        home: Scaffold(
          body: ChatTab(
            saarthi: const _Counter('Saarthi'),
            messages: const _Counter('Messages'),
            onSwipePastStart: () => before.add('home'),
            onSwipePastEnd: () => before.add('groups'),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  _testTab(
    'a section chosen while a screen is being built (a link, a route) reaches the tab and the switch alike',
    (t) async {
      ChatSections.current.value = ChatSection.messages;
      addTearDown(() => ChatSections.current.value = ChatSection.saarthi);
      Widget app({required bool choose}) => MaterialApp(
        theme: buildTheme(Brightness.dark),
        home: Scaffold(
          body: Column(
            children: [
              const ChatSectionSwitch(),
              Builder(
                builder: (context) {
                  if (choose) ChatSections.show(ChatSection.saarthi);
                  return const SizedBox.shrink();
                },
              ),
              const Expanded(
                child: ChatTab(
                  saarthi: _Counter('Saarthi'),
                  messages: _Counter('Messages'),
                ),
              ),
            ],
          ),
        ),
      );
      await t.pumpWidget(app(choose: false));
      await t.pumpAndSettle();
      expect(find.text('Messages 0'), findsOneWidget);
      await t.pumpWidget(app(choose: true));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(
        find.text('Saarthi 0'),
        findsOneWidget,
        reason: 'the tab shows the section',
      );
      expect(find.text('Messages 0'), findsNothing);
      expect(
        t.getSemantics(find.text('Saarthi').first),
        isSemantics(isSelected: true),
        reason: 'the switch agrees',
      );
    },
  );

  _testTab(
    'swiping moves between Saarthi and Messages, both ways, and the switch follows',
    (t) async {
      await pump(t);
      await t.fling(find.text('Saarthi 0'), const Offset(-400, 0), 1500);
      await t.pumpAndSettle();
      expect(ChatSections.current.value, ChatSection.messages);
      expect(find.text('Messages 0'), findsOneWidget);

      await t.fling(find.text('Messages 0'), const Offset(400, 0), 1500);
      await t.pumpAndSettle();
      expect(ChatSections.current.value, ChatSection.saarthi);
      expect(before, isEmpty);
    },
  );

  _testTab('the switch at the top pages too', (t) async {
    await pump(t);
    ChatSections.current.value = ChatSection.messages;
    await t.pumpAndSettle();
    expect(find.text('Messages 0'), findsOneWidget);
    expect(find.text('Saarthi 0'), findsNothing);
  });

  _testTab('both pages stay as they were while the other shows', (t) async {
    await pump(t);
    await t.tap(find.text('Saarthi 0'));
    await t.pump();
    ChatSections.current.value = ChatSection.messages;
    await t.pumpAndSettle();
    ChatSections.current.value = ChatSection.saarthi;
    await t.pumpAndSettle();
    expect(find.text('Saarthi 1'), findsOneWidget);
  });

  _testTab('swiping right past Saarthi goes to the tab before', (t) async {
    await pump(t);
    await t.fling(find.text('Saarthi 0'), const Offset(400, 0), 1500);
    await t.pumpAndSettle();
    expect(before, ['home']);
    expect(ChatSections.current.value, ChatSection.saarthi);
  });

  _testTab('swiping left past Messages goes to the tab after', (t) async {
    await pump(t);
    ChatSections.current.value = ChatSection.messages;
    await t.pumpAndSettle();
    await t.fling(find.text('Messages 0'), const Offset(-400, 0), 1500);
    await t.pumpAndSettle();
    expect(before, ['groups']);
    expect(ChatSections.current.value, ChatSection.messages);
  });

  _testTab(
    'a swipe switches in place: the screen does not slide with the finger',
    (t) async {
      await pump(t);
      final at = t.getTopLeft(find.text('Saarthi 0'));
      final g = await t.startGesture(t.getCenter(find.text('Saarthi 0')));
      for (var i = 0; i < 6; i++) {
        await g.moveBy(const Offset(-30, 0));
        await t.pump(const Duration(milliseconds: 16));
      }
      expect(
        t.getTopLeft(find.text('Saarthi 0')),
        at,
        reason: 'still where it was mid-swipe',
      );
      await g.up();
      await t.pumpAndSettle();
      expect(ChatSections.current.value, ChatSection.messages);
    },
  );

  _testTab('a slow, short drag is not a swipe', (t) async {
    await pump(t);
    await t.drag(find.text('Saarthi 0'), const Offset(-40, 0));
    await t.pumpAndSettle();
    expect(ChatSections.current.value, ChatSection.saarthi);
  });
}
