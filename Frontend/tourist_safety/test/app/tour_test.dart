import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tourist_safety/app/prompt_coordinator.dart';
import 'package:tourist_safety/app/tour/chapters.dart';
import 'package:tourist_safety/app/tour/tour.dart';
import 'package:tourist_safety/app/tour/tour_hand.dart';
import 'package:tourist_safety/app/tour/tour_later.dart';

/// Two tabs: the first with an item that can move and be tapped, and a page that can be swiped, the second with one item
/// that may have nothing in it yet.
class _App extends StatefulWidget {
  const _App({super.key});

  @override
  State<_App> createState() => _AppState();
}

class _AppState extends State<_App> {
  double top = 120;
  int tab = 0;
  final opened = <int>[];
  int swipes = 0, taps = 0, itemTaps = 0;
  bool filled = true;

  /// What the item does by itself.
  TourShow? show;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: tab == 1
        ? Center(
            child: TourSpot(
              filled ? 'second' : 'nothing',
              child: const SizedBox(width: 90, height: 40, child: Text('Second tab')),
            ),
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
                    ready: filled,
                    show: show,
                    child: GestureDetector(
                      onTap: () => itemTaps++,
                      child: Container(
                        width: 120,
                        height: 50,
                        decoration: BoxDecoration(color: Colors.teal, borderRadius: BorderRadius.circular(20)),
                      ),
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
const _swipe = TourStop('page', title: 'Swipe', text: 'It goes on', hand: TourHand.swipe);
const _live = TourStop('item', title: 'Use it', text: 'Right here', hand: TourHand.tap, live: true);
const _second = TourStop('second', title: 'Second', text: 'Another tab');
const _nothing = TourStop('nothing', title: 'Nothing yet', text: 'It comes later');

TourChapter _chapter(int tab, List<TourStop> stops, {TourStop? empty}) =>
    TourChapter(tab: tab, title: 'Tab $tab', icon: Icons.home, stops: stops, empty: empty);

void main() {
  late GlobalKey<_AppState> app;
  TourEnd? ended;

  /// The light never rests, so frames are run by hand.
  Future<void> run(WidgetTester t, [int ms = 1600]) async {
    for (var i = 0; i < ms ~/ 50; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  void change(void Function(_AppState s) how) {
    final s = app.currentState!;
    // ignore: invalid_use_of_protected_member
    s.setState(() => how(s));
  }

  Future<void> open(WidgetTester t, {bool lessMotion = false}) async {
    app = GlobalKey();
    await t.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: lessMotion),
          child: child!,
        ),
        home: _App(key: app),
      ),
    );
  }

  Future<void> start(
    WidgetTester t,
    List<TourChapter> chapters, {
    bool lessMotion = false,
    void Function(_AppState s)? first,
  }) async {
    ended = null;
    await open(t, lessMotion: lessMotion);
    if (first != null) {
      change(first);
      await t.pump();
    }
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

  testWidgets('where a swipe is shown, a swipe goes on; the page gets neither it nor a tap', (t) async {
    await start(t, [
      _chapter(0, [_swipe, _item]),
    ]);
    await t.tapAt(const Offset(20, 20));
    await run(t, 300);
    expect(find.text('Swipe'), findsOneWidget);

    await t.dragFrom(const Offset(600, 200), const Offset(-300, 10));
    await run(t, 2500);
    expect(find.text('The item'), findsOneWidget);
    expect((app.currentState!.swipes, app.currentState!.taps), (0, 0), reason: 'the tour moves the page itself');
  });

  testWidgets('goes on by itself when the time is up; a touch gives it the whole time again', (t) async {
    await start(t, [
      _chapter(0, [_item, _swipe]),
    ]);
    await run(t, 7000);
    await t.tap(find.text('The item'));
    await run(t, 7000);
    expect(find.text('The item'), findsOneWidget);
    await run(t, 5000);
    expect(find.text('Swipe'), findsOneWidget);
    await run(t, 12000);
    expect(ended, TourEnd.done);
  });

  testWidgets('an item that may be used takes taps in its light, the rest of the page does not', (t) async {
    await start(t, [
      _chapter(0, [_live, _swipe]),
    ]);
    expect(find.byType(TourFinger), findsOneWidget);
    await t.tapAt(const Offset(100, 145));
    await run(t, 300);
    expect(app.currentState!.itemTaps, 1);
    expect(find.byType(TourFinger), findsNothing, reason: 'they found it');
    expect(find.text('Use it'), findsOneWidget, reason: 'using it does not end the stop');
    await t.tap(find.text('A button on the page'), warnIfMissed: false);
    await run(t, 300);
    expect(app.currentState!.taps, 0);
  });

  testWidgets('an item shows itself, and puts everything back when the light goes', (t) async {
    final did = <String>[];
    Offset? tip;
    Future<void> show(TourStage tour) async {
      try {
        if (!await tour.finger(TourHand.hold)) return;
        did.add('held');
        tip = tour.tip;
        tour.look('page');
        await tour.wait(const Duration(seconds: 60));
      } finally {
        did.add('put back');
      }
    }

    await start(t, [
      _chapter(0, [_item, _swipe]),
    ], first: (s) => s.show = show);
    await run(t, 2000);
    expect(did, ['held']);
    expect(const Rect.fromLTWH(40, 120, 120, 56).contains(tip!), isTrue, reason: 'the finger was on the item: $tip');
    expect(Tour.light.value!.width, greaterThan(400), reason: 'the light went to what it opened');
    await t.tap(find.text('Next'));
    await run(t);
    expect(did.last, 'put back');
    expect(find.text('Swipe'), findsOneWidget);
  });

  testWidgets('a tab with nothing in it says so, and the tour goes on', (t) async {
    await start(t, [
      _chapter(1, [_second, _gone], empty: _nothing),
      _chapter(0, [_swipe]),
    ], first: (s) => s.filled = false);
    expect(find.text('Nothing yet'), findsOneWidget);
    await t.tap(find.text('Next'));
    await run(t, 2500);
    expect(find.text('Swipe'), findsOneWidget);
  });

  testWidgets('what had nothing to show comes later, by itself and once', (t) async {
    SharedPreferences.setMockInitialValues({});
    StartupGates.markContentReady();
    final later = TourLater(tips: const [_live, _second], now: () => t.binding.clock.now());
    await open(t);
    change((s) => s.filled = false);
    await later.start(calm: () => true, rest: const Duration(seconds: 5));
    await run(t, 12000);
    expect(Tour.showing.value, isFalse, reason: 'there is nothing in it yet');

    change((s) => s.filled = true);
    await run(t, 4500);
    expect(find.text('Use it'), findsOneWidget);
    expect(find.text('Got it'), findsOneWidget);

    // Doing it is the best answer: the tip thanks and goes.
    await t.tapAt(const Offset(100, 145));
    await run(t, 2500);
    expect(app.currentState!.itemTaps, 1);
    expect(Tour.showing.value, isFalse);

    // Not again, and the next one not right behind it.
    change((s) => s.tab = 1);
    await run(t, 20000);
    expect(Tour.showing.value, isFalse);
    await run(t, 170000);
    expect(find.text('Second'), findsOneWidget);
    await t.tap(find.text('No more tips'));
    await run(t);
    later.stop();

    final again = TourLater(tips: const [_live, _second], now: () => t.binding.clock.now());
    await again.start(calm: () => true, rest: Duration.zero);
    change((s) => s.tab = 0);
    await run(t, 8000);
    expect(Tour.showing.value, isFalse, reason: 'no more tips, also the next time');
    again.stop();
  });

  testWidgets('who does it before is not told about it', (t) async {
    SharedPreferences.setMockInitialValues({});
    final later = TourLater(tips: const [_live], now: () => t.binding.clock.now());
    await open(t);
    await later.start(calm: () => true, rest: const Duration(seconds: 6));
    await run(t, 2000);
    await t.tapAt(const Offset(100, 145));
    await run(t, 15000);
    expect(Tour.showing.value, isFalse);
    later.stop();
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
    final stops = [
      for (final c in appTour()) ...[?c.empty, ...c.stops],
      ...appTips(),
    ];
    for (final s in stops) {
      expect(s.text.split(' ').length, lessThanOrEqualTo(12), reason: s.title);
      for (final (_, words) in s.points) {
        expect(words.split(' ').length, lessThanOrEqualTo(8), reason: s.title);
      }
    }
    expect({for (final s in appTips()) s.spot}, hasLength(appTips().length));
  });
}
