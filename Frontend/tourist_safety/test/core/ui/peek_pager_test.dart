import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/core/ui/peek_pager.dart';

void main() {
  int? tapped;
  setUp(() => tapped = null);

  Widget host(int count, {bool still = false}) => MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(size: const Size(400, 800), disableAnimations: still),
      child: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(20),
          child: PeekPager(
            count: count,
            height: 90,
            itemBuilder: (_, i) => GestureDetector(
              onTap: () => tapped = i,
              child: ColoredBox(
                color: Colors.teal,
                child: SizedBox.expand(child: Text('Card $i')),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  void phone(WidgetTester t) {
    t.view
      ..physicalSize = const Size(400, 800)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
  }

  testWidgets('the next card looks in from the side, and the count is said', (t) async {
    phone(t);
    await t.pumpWidget(host(3, still: true));
    final second = t.getRect(find.text('Card 1'));
    expect(second.left, inInclusiveRange(300, 380), reason: 'a part of it is on the screen');
    expect(find.text('1 of 3'), findsOneWidget);
    await t.fling(find.byType(PageView), const Offset(-300, 0), 1200);
    await t.pumpAndSettle();
    expect(find.text('2 of 3'), findsOneWidget);
  });

  testWidgets('one card takes the whole width and promises nothing', (t) async {
    phone(t);
    await t.pumpWidget(host(1));
    await t.pumpAndSettle(const Duration(seconds: 2));
    expect(find.textContaining(' of '), findsNothing);
    expect(t.getSize(find.byType(ColoredBox).last).width, greaterThan(300));
  });

  testWidgets('the first time it moves a little by itself, then rests where it was', (t) async {
    phone(t);
    await t.pumpWidget(host(3));
    final rest = t.getTopLeft(find.text('Card 0')).dx;
    var moved = 0.0;
    for (var i = 0; i < 60; i++) {
      await t.pump(const Duration(milliseconds: 50));
      moved = (rest - t.getTopLeft(find.text('Card 0')).dx) > moved
          ? rest - t.getTopLeft(find.text('Card 0')).dx
          : moved;
    }
    expect(moved, inInclusiveRange(12, 60));
    expect(t.getTopLeft(find.text('Card 0')).dx, closeTo(rest, 0.5));
    expect(find.text('1 of 3'), findsOneWidget);
  });

  testWidgets('a tap in the middle of the little move opens the card', (t) async {
    phone(t);
    await t.pumpWidget(host(3));
    final rest = t.getTopLeft(find.text('Card 0')).dx;
    await t.pump(const Duration(milliseconds: 900));
    await t.pump(const Duration(milliseconds: 250));
    expect(t.getTopLeft(find.text('Card 0')).dx, lessThan(rest - 10));
    await t.tap(find.text('Card 0'));
    expect(tapped, 0);
    await t.pumpAndSettle();
  });
}
