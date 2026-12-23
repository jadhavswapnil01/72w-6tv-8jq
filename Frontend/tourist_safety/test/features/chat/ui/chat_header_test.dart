import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/app/theme/app_theme.dart';
import 'package:tourist_safety/core/net/connectivity_service.dart';
import 'package:tourist_safety/features/ai/assistant/assistant_tools.dart';
import 'package:tourist_safety/features/ai/assistant/chat_deck.dart';
import 'package:tourist_safety/features/chat/ui/chat_header.dart';
import 'package:tourist_safety/features/chat/ui/chat_sections.dart';
import 'package:tourist_safety/providers/sse_providers.dart';

Widget app(Widget body) => ProviderScope(
  overrides: [netStateProvider.overrideWith((ref) => Stream.value(NetState.initial))],
  child: MaterialApp(theme: buildTheme(Brightness.light), home: Scaffold(body: body)),
);

void main() {
  testWidgets('title, buttons and switch are one solid block from the top edge down', (t) async {
    t.view.physicalSize = const Size(1080, 2400);
    t.view.devicePixelRatio = 3;
    t.view.padding = const FakeViewPadding(top: 90);
    addTearDown(t.view.reset);
    IconButton button(String name) => IconButton(tooltip: name, icon: const Icon(Iconsax.cpu), onPressed: () {});
    await t.pumpWidget(
      app(
        Stack(
          children: [
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: ChatHeader(
                title: 'Saarthi',
                icon: Iconsax.magic_star,
                actions: [button('one'), button('two'), button('three')],
              ),
            ),
          ],
        ),
      ),
    );
    await t.pumpAndSettle();
    final block = t.getRect(find.byKey(ChatHeader.blockKey));
    expect(block.topLeft, Offset.zero);
    expect(block.width, 360);
    expect(block.height, lessThan(140), reason: 'status bar 30 included');
    final box = t.widget<AnimatedContainer>(find.byKey(ChatHeader.blockKey)).decoration! as BoxDecoration;
    expect(box.color!.a, 1, reason: 'nothing shows through');
    final section = t.getRect(find.byType(ChatSectionSwitch));
    expect(block.contains(section.topLeft) && block.contains(section.bottomRight), isTrue);
    expect(t.getSize(find.byType(HeaderIconGroup)).width, lessThanOrEqualTo(116));
    expect(t.getSize(find.byTooltip('two')).height, greaterThanOrEqualTo(44));
  });

  testWidgets('the sources stack sits close above the reply', (t) async {
    for (final n in [1, 2, 5]) {
      await t.pumpWidget(
        app(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ThinkingDeck(
                key: ValueKey(n),
                steps: [for (var i = 0; i < n; i++) ToolStep('Checked $i')..done = true],
                sources: const [],
              ),
              const SizedBox(key: Key('reply'), height: 40, width: 100),
            ],
          ),
        ),
      );
      await t.pumpAndSettle();
      final cards = find.descendant(of: find.byType(ThinkingDeck), matching: find.byType(DecoratedBox));
      final lowest = [for (final e in cards.evaluate()) t.getRect(find.byWidget(e.widget)).bottom].reduce((a, b) => a > b ? a : b);
      final gap = t.getRect(find.byKey(const Key('reply'))).top - lowest;
      expect(gap, inInclusiveRange(2, 8), reason: '$n cards');
    }
  });
}
