import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/features/ai/assistant/assistant_tools.dart';
import 'package:tourist_safety/features/ai/assistant/chat_deck.dart';

void main() {
  testWidgets('the deck is one card and a half, fans out on a tap and folds on a tap elsewhere', (tester) async {
    final steps = [
      ToolStep('Read the city guide')..done = true,
      ToolStep('Searched the web')..done = true,
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              ThinkingDeck(
                steps: steps,
                sources: const [
                  {'title': 'Best breakfast in Ooty', 'url': 'https://example.com/a'},
                ],
              ),
              Expanded(child: Container(key: const ValueKey('elsewhere'), color: Colors.white)),
            ],
          ),
        ),
      ),
    );
    expect(find.text('Checked 2 things  ·  1 source'), findsOneWidget);
    expect(find.text('Best breakfast in Ooty'), findsNothing);

    await tester.tap(find.text('Checked 2 things  ·  1 source'));
    await tester.pumpAndSettle();
    expect(find.text('Read the city guide'), findsOneWidget);
    expect(find.text('Searched the web'), findsOneWidget);
    expect(find.text('Best breakfast in Ooty'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('elsewhere')));
    await tester.pumpAndSettle();
    expect(find.text('Best breakfast in Ooty'), findsNothing);
    expect(find.text('Checked 2 things  ·  1 source'), findsOneWidget);
  });
}
