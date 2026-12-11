import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/screens/groups/create_group_screen.dart';

void main() {
  testWidgets('choosing Private moves the visibility choice off Invite Only', (t) async {
    final semantics = t.ensureSemantics();
    await t.pumpWidget(const ProviderScope(child: MaterialApp(home: CreateGroupScreen())));
    await t.pumpAndSettle();

    await t.scrollUntilVisible(find.text('Private'), 200, scrollable: find.byType(Scrollable).first);
    // Out from under the floating top bar, which sits over the list.
    await Scrollable.ensureVisible(t.element(find.text('Private')), alignment: 0.5);
    await t.pumpAndSettle();
    expect(t.getSemantics(find.text('Invite Only')), isSemantics(isChecked: true));
    expect(t.getSemantics(find.text('Private')), isSemantics(isChecked: false));

    await t.tap(find.text('Private'));
    await t.pumpAndSettle();

    expect(t.getSemantics(find.text('Private')), isSemantics(isChecked: true));
    expect(t.getSemantics(find.text('Invite Only')), isSemantics(isChecked: false));
    semantics.dispose();
  });
}
