import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/features/map/map_pieces.dart';

void main() {
  Widget host({DateTime? selected, ValueChanged<DateTime?>? onSelected, bool reader = false}) => MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(accessibleNavigation: reader),
      child: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: ZoneTimeButton(selected: selected, onSelected: onSelected ?? (_) {}),
        ),
      ),
    ),
  );

  testWidgets('small at first, opens sideways, and closes by itself after three seconds without a touch', (t) async {
    await t.pumpWidget(host());
    expect(find.text('Now'), findsOneWidget);
    expect(find.text('In 3 hours'), findsNothing);
    final small = t.getSize(find.byType(ZoneTimeButton));
    await t.tap(find.text('Now'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('In 3 hrs'), findsOneWidget);
    expect(t.getSize(find.byType(ZoneTimeButton)).width, greaterThan(small.width * 2));
    expect(t.getSize(find.byType(ZoneTimeButton)).height, small.height);
    await t.pump(const Duration(milliseconds: 2400));
    expect(find.text('In 3 hrs'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 200));
    await t.pumpAndSettle();
    expect(find.text('In 3 hrs'), findsNothing);
    expect(t.getSize(find.byType(ZoneTimeButton)), small);
  });

  testWidgets('a choice starts the three seconds anew, and stays readable when it is small again', (t) async {
    DateTime? chosen;
    await t.pumpWidget(
      StatefulBuilder(builder: (_, set) => host(selected: chosen, onSelected: (d) => set(() => chosen = d))),
    );
    await t.tap(find.text('Now'));
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 2));
    await t.tap(find.text('In 3 hrs'));
    expect(chosen!.difference(DateTime.now()).inMinutes, inInclusiveRange(178, 180));
    await t.pump(const Duration(milliseconds: 2500));
    expect(find.text('Tomorrow'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 600));
    await t.pumpAndSettle();
    expect(find.text('Tomorrow'), findsNothing);
    expect(find.text('In 3 hours'), findsOneWidget);
  });

  testWidgets('a time that is none of the choices any more is said as the clock says it', (t) async {
    final now = DateTime.now();
    await t.pumpWidget(host(selected: now.add(const Duration(days: 3))));
    expect(find.text('Now'), findsNothing);
    expect(find.textContaining(RegExp(r'\d:\d\d')), findsOneWidget);
  });

  testWidgets('with a screen reader it stays open', (t) async {
    await t.pumpWidget(host(reader: true));
    await t.tap(find.text('Now'));
    await t.pump(const Duration(seconds: 10));
    await t.pumpAndSettle();
    expect(find.text('In 3 hrs'), findsOneWidget);
  });
}
