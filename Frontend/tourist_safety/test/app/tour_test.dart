import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/app/tour/chapters.dart';
import 'package:tourist_safety/app/tour/tour.dart';
import 'package:tourist_safety/app/tour/tour_hand.dart';

/// Two tabs: the first with an item that can move and a page that can be swiped, the second with one item.
class _App extends StatefulWidget {
  const _App({super.key});

  @override
  State<_App> createState() => _AppState();
}

class _AppState extends State<_App> {
  double top = 120;
  int tab = 0;
  final opened = <int>[];
  int swipes = 0, taps = 0;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: tab == 1
        ? const Center(
            child: TourSpot('second', child: SizedBox(width: 90, height: 40, child: Text('Second tab'))),
          )
        : GestureDetector(
            behavior: HitTestBehavior.translucent,
            onHorizontalDragEnd: (_) => setState(() => swipes++),
            child: Stack(
              fit: StackFit.expand,
              children: [
                Positioned(
                  top: top,
                  left: 40,
                  child: TourSpot(
                    'item',
                    child: Container(
                      width: 120,
                      height: 50,
                      decoration: BoxDecoration(color: Colors.teal, borderRadius: BorderRadius.circular(20)),
                    ),
                  ),
                ),
                Positioned.fill(
                  top: 60,
                  bottom: 60,
                  child: TourSpot(
                    'page',
                    child: Align(
                      alignment: Alignment.center,
                      child: TextButton(onPressed: () => taps++, child: const Text('A button on the page')),
                    ),
                  ),
                ),
              ],
            ),
          ),
  );
}

const _item = TourStop('item', title: 'The item', text: 'It moves', hand: TourHand.tap);
const _gone = TourStop('nowhere', title: 'Nothing', text: 'Not on screen');
const _swipe = TourStop('page', title: 'Swipe', text: 'Try it', hand: TourHand.swipe, tryIt: true);
const _second = TourStop('second', title: 'Second', text: 'Another tab');

TourChapter _chapter(int tab, List<TourStop> stops) =>
    TourChapter(tab: tab, title: 'Tab $tab', icon: Icons.home, stops: stops);

void main() {
  late GlobalKey<_AppState> app;
  TourEnd? ended;

  /// The light never rests, so frames are run by hand.
  Future<void> run(WidgetTester t, [int ms = 1600]) async {
    for (var i = 0; i < ms ~/ 50; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> start(WidgetTester t, List<TourChapter> chapters, {bool lessMotion = false}) async {
    app = GlobalKey();
    ended = null;
    await t.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: lessMotion),
          child: child!,
        ),
        home: _App(key: app),
      ),
    );
    Tour.play(
      app.currentContext!,
      chapters,
      openTab: (i) {
        final s = app.currentState!;
        s.opened.add(i);
        // ignore: invalid_use_of_protected_member
        s.setState(() => s.tab = i);
      },
    ).then((how) => ended = how);
    await run(t);
  }

  testWidgets('the light stays on an item that moves, in its own shape', (t) async {
    await start(t, [
      _chapter(0, [_item]),
    ]);
    expect(find.text('The item'), findsOneWidget);
    void onItem() {
      final light = Tour.light.value!;
      final item = Rect.fromLTWH(40, app.currentState!.top, 120, 50);
      expect(light.outerRect.center, within(distance: 0.5, from: item.center));
      expect(light.outerRect.width, greaterThanOrEqualTo(item.width));
      expect(light.outerRect.width, lessThan(item.width + 24));
      expect(light.tlRadiusX, inInclusiveRange(20, 30), reason: 'the corners of the item, a little larger');
    }

    onItem();
    for (final top in [180.0, 260.0, 340.0]) {
      // ignore: invalid_use_of_protected_member
      app.currentState!.setState(() => app.currentState!.top = top);
      await t.pump(const Duration(milliseconds: 16));
      await t.pump(const Duration(milliseconds: 16));
      onItem();
    }
  });

  testWidgets('an item that is not there is skipped', (t) async {
    await start(t, [
      _chapter(0, [_gone, _item, _gone]),
      _chapter(1, [_gone, _second]),
    ]);
    await run(t, 4000); // the first item of a tab may still be loading: it is given time
    expect(find.text('The item'), findsOneWidget);
    await t.tap(find.text('Next'));
    await run(t, 9000);
    expect(find.text('Second'), findsOneWidget);
    await t.tap(find.text('Done'));
    await run(t);
    expect((ended, Tour.showing.value), (TourEnd.done, false));
  });

  testWidgets('a swipe on the page goes through and moves the tour on; a tap does not', (t) async {
    await start(t, [
      _chapter(0, [_swipe, _item]),
    ]);
    await t.tap(find.text('A button on the page'), warnIfMissed: false);
    await run(t, 300);
    expect(app.currentState!.taps, 0, reason: 'nothing on the page is pressed by accident');
    expect(find.text('Swipe'), findsOneWidget);

    await t.dragFrom(const Offset(600, 200), const Offset(-300, 10));
    await run(t, 2500);
    expect(app.currentState!.swipes, 1);
    expect(find.text('The item'), findsOneWidget);
  });

  testWidgets('Skip ends all chapters', (t) async {
    await start(t, [
      _chapter(0, [_item]),
      _chapter(1, [_second]),
    ]);
    await t.tap(find.text('Skip'));
    await run(t, 600);
    expect((ended, Tour.showing.value), (TourEnd.skipped, false));
    expect(app.currentState!.opened, isNot(contains(1)));
    expect(find.text('The item'), findsNothing);
  });

  testWidgets('less motion: no moving finger', (t) async {
    await start(t, [
      _chapter(0, [_item]),
    ]);
    expect(find.byType(TourFinger), findsOneWidget);
    await t.tap(find.text('Done'));
    await run(t, 600);
    await start(t, [
      _chapter(0, [_item]),
    ], lessMotion: true);
    expect(find.text('The item'), findsOneWidget);
    expect(find.byType(TourFinger), findsNothing);
  });

  testWidgets('something urgent on top: the tour gives way at once', (t) async {
    await start(t, [
      _chapter(0, [_item]),
    ]);
    showDialog<void>(context: app.currentContext!, builder: (_) => const AlertDialog(title: Text('SOS from Asha')));
    await run(t, 600);
    expect((ended, Tour.showing.value), (TourEnd.gaveWay, false));
    expect(find.text('SOS from Asha'), findsOneWidget);
    expect(find.text('The item'), findsNothing);
  });

  test('a title and at most twelve words', () {
    for (final c in appTour()) {
      for (final s in c.stops) {
        expect(s.text.split(' ').length, lessThanOrEqualTo(12), reason: s.title);
      }
    }
  });
}
