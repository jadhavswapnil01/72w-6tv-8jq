import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/widgets/two_column_grid.dart';

Widget _box(String label, double height) => SizedBox(key: ValueKey(label), height: height, child: Text(label));

Future<void> _pump(WidgetTester t, List<Widget> children) => t.pumpWidget(MaterialApp(
      home: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(width: 312, child: TwoColumnGrid(spacing: 12, runSpacing: 8, children: children)),
      ),
    ));

Rect _rect(WidgetTester t, String label) => t.getRect(find.byKey(ValueKey(label)));

void main() {
  testWidgets('places children two per row, in reading order, splitting the width evenly', (t) async {
    await _pump(t, [_box('a', 40), _box('b', 40), _box('c', 40)]);
    final a = _rect(t, 'a'), b = _rect(t, 'b'), c = _rect(t, 'c');
    expect(a.width, 150);
    expect(b.width, 150);
    expect(b.left - a.right, 12, reason: 'the gap between the columns');
    expect(b.top, a.top);
    expect(c.left, a.left, reason: 'an odd last child sits in the left column');
    expect(c.width, 150);
    expect(c.top - a.bottom, 8, reason: 'the gap between rows');
  });

  testWidgets('both children in a row take the taller one\'s height', (t) async {
    await _pump(t, [_box('short', 30), _box('tall', 90), _box('next', 30)]);
    expect(_rect(t, 'short').height, 90);
    expect(_rect(t, 'tall').height, 90);
    expect(_rect(t, 'next').top, 98);
  });

  testWidgets('no children takes no space', (t) async {
    await _pump(t, const []);
    expect(t.getSize(find.byType(TwoColumnGrid)).height, 0);
  });
}
