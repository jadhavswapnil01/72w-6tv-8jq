import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/app/theme/tokens.dart';
import 'package:tourist_safety/app/shell/edge_scrims.dart';
import 'package:tourist_safety/app/shell/keyboard_aware_bar.dart';
import 'package:tourist_safety/app/shell/saarthi_top_bar.dart';
import 'package:tourist_safety/app/shell/shell_tabs.dart';
import 'package:tourist_safety/app/theme/app_theme.dart';
import 'package:tourist_safety/core/net/connectivity_service.dart';

Widget _app(Widget child, {EdgeInsets padding = EdgeInsets.zero}) => ProviderScope(
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        home: MediaQuery(
          data: MediaQueryData(size: const Size(400, 800), padding: padding),
          child: Scaffold(body: child),
        ),
      ),
    );

void main() {
  group('barMotion', () {
    test('opening the keyboard hides the bar instantly', () {
      expect(barMotion(wasHidden: false, hidden: true), BarMotion.hideInstantly);
    });
    test('closing the keyboard slides the bar in', () {
      expect(barMotion(wasHidden: true, hidden: false), BarMotion.slideIn);
    });
    test('no change, no motion', () {
      expect(barMotion(wasHidden: false, hidden: false), BarMotion.none);
      expect(barMotion(wasHidden: true, hidden: true), BarMotion.none);
    });
  });

  for (final b in Brightness.values) {
    testWidgets('$b: the status bar strip is the page background, so content never shows through it', (t) async {
      final theme = buildTheme(b);
      await t.pumpWidget(MaterialApp(
        theme: theme,
        home: const MediaQuery(
          data: MediaQueryData(padding: EdgeInsets.only(top: 30)),
          child: Align(alignment: Alignment.topCenter, child: TopScrim()),
        ),
      ));
      final box = t.widget<DecoratedBox>(find.descendant(of: find.byType(TopScrim), matching: find.byType(DecoratedBox)));
      final g = (box.decoration as BoxDecoration).gradient! as LinearGradient;
      final page = theme.scaffoldBackgroundColor;
      expect(g.colors.first, page);
      expect(g.colors[1], page, reason: 'solid down to the bottom of the status bar');
      expect(g.stops![1], closeTo(30 / topScrimExtent(const EdgeInsets.only(top: 30)), 1e-9));
      expect(g.colors.last.a, 0);
    });
  }

  test('scrim extents follow the spec (top: status bar + 72, bottom: bar + 24 + inset)', () {
    const insets = EdgeInsets.only(top: 24, bottom: 16);
    expect(topScrimExtent(insets), 96);
    expect(bottomScrimExtent(insets), 16 + AppBars.bottomGap + AppBars.bottomHeight + 24);
  });

  test('NetState.offline and serverDown: no internet vs dead server', () {
    expect(NetState.initial.offline, isFalse);
    expect(const NetState(online: true, internet: Reach.yes, backend: Reach.yes, transport: Transport.wifi).offline, isFalse);
    expect(const NetState(online: true, internet: Reach.yes, backend: Reach.no, transport: Transport.wifi).offline, isFalse);
    expect(const NetState(online: true, internet: Reach.yes, backend: Reach.no, transport: Transport.wifi).serverDown, isTrue);
    expect(const NetState(online: true, internet: Reach.no, transport: Transport.wifi).offline, isTrue);
    expect(const NetState(online: false, internet: Reach.no, transport: Transport.none).offline, isTrue);
  });

  test('tabs swipe everywhere except on the map and in Chat (which pages its own sections)', () {
    expect([ShellTabs.home, ShellTabs.chat, ShellTabs.trip, ShellTabs.map], [0, 1, 2, 3], reason: 'bar order');
    expect(ShellTabs.swipeEnabledOn(ShellTabs.home), isTrue);
    expect(ShellTabs.swipeEnabledOn(ShellTabs.chat), isFalse, reason: 'the Chat tab pages between Saarthi and Messages itself');
    expect(ShellTabs.swipeEnabledOn(ShellTabs.trip), isTrue);
    expect(ShellTabs.swipeEnabledOn(ShellTabs.map), isFalse);
  });

  testWidgets('keyboard open removes the bar in the same frame; close slides it back in 250 ms', (tester) async {
    const bar = SizedBox(key: Key('bar'), height: 68, width: 300);
    await tester.pumpWidget(_app(const KeyboardAwareBar(keyboardOpen: false, child: bar)));
    expect(find.byKey(const Key('bar')), findsOneWidget);

    await tester.pumpWidget(_app(const KeyboardAwareBar(keyboardOpen: true, child: bar)));
    expect(find.byKey(const Key('bar')), findsNothing);

    await tester.pumpWidget(_app(const KeyboardAwareBar(keyboardOpen: false, child: bar)));
    expect(find.byKey(const Key('bar')), findsOneWidget);
    final slide = tester.widget<SlideTransition>(
      find.ancestor(of: find.byKey(const Key('bar')), matching: find.byType(SlideTransition)).first,
    );
    expect(slide.position.value.dy, greaterThan(0)); // starts below its resting place
    await tester.pump(const Duration(milliseconds: 260));
    expect(slide.position.value.dy, 0);
  });

  testWidgets('top bar shows the Offline chip only when offline', (tester) async {
    await tester.pumpWidget(_app(const SaarthiTopBar(title: 'My Groups', offline: true), padding: const EdgeInsets.only(top: 24)));
    expect(find.text('My Groups'), findsOneWidget);
    expect(find.text('Offline'), findsOneWidget);

    await tester.pumpWidget(_app(const SaarthiTopBar(title: 'My Groups', offline: false), padding: const EdgeInsets.only(top: 24)));
    expect(find.text('Offline'), findsNothing);
  });

  testWidgets('top bar sits below the status bar, 56 high, 12 from the edges', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(const SaarthiTopBar(title: 'Chat', offline: false), padding: const EdgeInsets.only(top: 24)));
    final rect = tester.getRect(find.byKey(SaarthiTopBar.barKey));
    expect(rect.top, greaterThanOrEqualTo(24));
    expect(rect.height, 56);
    expect(rect.left, 12);
    expect(rect.right, 400 - 12);
  });

  testWidgets('the shadow of the top bar stays out of the status bar: clipped at its edge, faded in across the gap', (t) async {
    t.view.physicalSize = const Size(400, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app(const SaarthiTopBar(title: 'Chat', offline: false), padding: const EdgeInsets.only(top: 24)));
    final guard = find.ancestor(of: find.byKey(SaarthiTopBar.barKey), matching: find.byType(BelowStatusBar));
    expect(guard, findsOneWidget);
    final clip = find.descendant(of: guard, matching: find.byType(ClipRect)).first;
    expect(t.getRect(clip).top, 24, reason: 'nothing of the bar is drawn over the status bar');
    expect(t.getRect(clip).left, 0, reason: 'the shadow spreads to the sides');
    expect(t.getRect(clip).right, 400);
    expect(find.descendant(of: guard, matching: find.byType(ShaderMask)), findsOneWidget, reason: 'no hard edge');
    expect(t.getRect(find.byKey(SaarthiTopBar.barKey)).top, 24 + 8, reason: 'the bar stays where it was');
  });
}
