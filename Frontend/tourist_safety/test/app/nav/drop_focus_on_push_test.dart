import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/app/nav/drop_focus_on_push.dart';

void main() {
  Future<NavigatorState> pumpField(WidgetTester t) async {
    await t.pumpWidget(MaterialApp(
      navigatorObservers: [DropFocusOnPush()],
      home: const Scaffold(body: TextField()),
    ));
    await t.tap(find.byType(TextField));
    await t.pump();
    return t.state<NavigatorState>(find.byType(Navigator));
  }

  bool focused(WidgetTester t) =>
      FocusManager.instance.primaryFocus?.context?.findAncestorStateOfType<EditableTextState>() != null;

  testWidgets('a screen opened over a text field, then closed, leaves the keyboard down', (t) async {
    final nav = await pumpField(t);
    expect(focused(t), isTrue);
    nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('Offline models'))));
    await t.pumpAndSettle();
    nav.pop();
    await t.pumpAndSettle();
    expect(focused(t), isFalse);
  });

  testWidgets('a dialog over the field gives it back its focus when closed', (t) async {
    final nav = await pumpField(t);
    showDialog<void>(context: nav.context, builder: (_) => const AlertDialog(content: Text('Sure?')));
    await t.pumpAndSettle();
    nav.pop();
    await t.pumpAndSettle();
    expect(focused(t), isTrue);
  });
}
