import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skeletonizer/skeletonizer.dart';
import 'package:tourist_safety/widgets/loading_skeleton.dart';

/// Skeletonizer's constructor builds a private subclass, so match by type test.
final skeleton = find.byWidgetPredicate((w) => w is Skeletonizer);

Widget host(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  testWidgets('a quick load shows nothing in between (no flash of placeholders)', (t) async {
    await t.pumpWidget(host(const LoadingSkeleton(child: Text('placeholder'))));
    expect(find.text('placeholder'), findsNothing);
    expect(skeleton, findsNothing);
  });

  testWidgets('a slower load shows the placeholders as a skeleton', (t) async {
    await t.pumpWidget(host(const LoadingSkeleton(child: Text('placeholder'))));
    await t.pump(LoadingSkeleton.defaultDelay);
    expect(skeleton, findsOneWidget);
    expect(find.text('placeholder'), findsOneWidget);
  });

  testWidgets('it can be told there is nothing to wait for (tests, saved copies)', (t) async {
    await t.pumpWidget(host(const LoadingSkeleton(delay: Duration.zero, child: Text('placeholder'))));
    expect(skeleton, findsOneWidget);
  });
}
