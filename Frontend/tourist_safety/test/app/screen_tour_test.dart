import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/app/screen_tour.dart';

class _Screen extends StatefulWidget {
  const _Screen({super.key, this.gap = 0, this.mountB = true});

  /// Space above the targets, to put them below the fold.
  final double gap;
  final bool mountB;

  @override
  State<_Screen> createState() => _ScreenState();
}

class _ScreenState extends State<_Screen> with ScreenTour<_Screen> {
  final a = GlobalKey();
  final b = GlobalKey();
  int ended = 0;

  List<TourStep> get steps => [
    TourStep(a, title: 'Step A', body: 'About A'),
    TourStep(b, title: 'Step B', body: 'About B'),
  ];

  @override
  void onTourEnded() => ended++;

  @override
  Widget build(BuildContext context) => Scaffold(
    // Like Home: one scroll view, every child built (a lazy list never builds a target far below).
    body: SingleChildScrollView(
      child: Column(
        children: [
          SizedBox(height: widget.gap),
          KeyedSubtree(
            key: a,
            child: const SizedBox(height: 48, child: Text('Target A')),
          ),
          if (widget.mountB)
            KeyedSubtree(
              key: b,
              child: const SizedBox(height: 48, child: Text('Target B')),
            ),
          const SizedBox(height: 600),
        ],
      ),
    ),
  );
}

void main() {
  final screen = GlobalKey<_ScreenState>();

  /// The coach mark defers work with zero-delay timers, which pumpAndSettle alone does not run.
  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    await t.pumpAndSettle();
  }

  Future<_ScreenState> pumpScreen(
    WidgetTester t, {
    double gap = 0,
    bool mountB = true,
  }) async {
    await t.pumpWidget(
      MaterialApp(
        home: _Screen(key: screen, gap: gap, mountB: mountB),
      ),
    );
    return screen.currentState!;
  }

  testWidgets('Next walks through the steps and Got it ends the tour', (
    t,
  ) async {
    final s = await pumpScreen(t);
    expect(s.startTour(s.steps), isTrue);
    await settle(t);
    expect(find.text('Step A'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.label == 'Step 1 of 2',
      ),
      findsOneWidget,
    );
    expect(
      find.text('Back'),
      findsNothing,
      reason: 'nothing to go back to on the first step',
    );

    await t.tap(find.text('Next'));
    await settle(t);
    expect(find.text('Step B'), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'Step 2 of 2'), findsOneWidget);
    expect(
      find.text('Skip'),
      findsNothing,
      reason: 'the last step has nothing left to skip',
    );

    await t.tap(find.text('Got it'));
    await settle(t);
    expect(find.text('Step B'), findsNothing);
    expect(s.ended, 1);
    expect(s.tourShowing, isFalse);
  });

  testWidgets('Skip ends the tour at once', (t) async {
    final s = await pumpScreen(t);
    s.startTour(s.steps);
    await settle(t);
    await t.tap(find.text('Skip'));
    await settle(t);
    expect(find.text('Step A'), findsNothing);
    expect(s.ended, 1);
  });

  testWidgets('a step whose target is not on screen is left out', (t) async {
    final s = await pumpScreen(t, mountB: false);
    s.startTour(s.steps);
    await settle(t);
    expect(
      find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.label == 'Step 1 of 1',
      ),
      findsOneWidget,
    );
    expect(find.text('Got it'), findsOneWidget);
  });

  testWidgets('with no target on screen there is no tour', (t) async {
    final s = await pumpScreen(t);
    expect(
      s.startTour([TourStep(GlobalKey(), title: 'Gone', body: '')]),
      isFalse,
    );
    await settle(t);
    expect(find.text('Gone'), findsNothing);
    expect(s.tourShowing, isFalse);
  });

  testWidgets(
    'leaving the screen mid-tour takes the tour down and releases the queue',
    (t) async {
      final s = await pumpScreen(t);
      s.startTour(s.steps);
      await settle(t);
      await t.pumpWidget(const MaterialApp(home: SizedBox()));
      await settle(t);
      expect(find.text('Step A'), findsNothing);
      expect(s.ended, 1);
    },
  );

  testWidgets(
    'a step below the fold is scrolled into view before it is shown',
    (t) async {
      final s = await pumpScreen(t, gap: 3000);
      s.startTour(s.steps);
      await settle(t);
      final target = t.getRect(find.text('Target A'));
      final screenSize = t.view.physicalSize / t.view.devicePixelRatio;
      expect(target.top, greaterThanOrEqualTo(0));
      expect(target.bottom, lessThanOrEqualTo(screenSize.height));
      expect(find.text('Step A'), findsOneWidget);
    },
  );
}
