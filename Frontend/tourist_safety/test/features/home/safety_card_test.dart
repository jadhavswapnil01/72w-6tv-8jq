import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:skeletonizer/skeletonizer.dart';
import 'package:tourist_safety/app/theme/app_theme.dart';
import 'package:tourist_safety/features/home/safety_card.dart';

final now = DateTime(2026, 12, 3, 12);
const allClear = [
  'No active danger zones detected at this location',
  'Environmental and health factors are optimal',
];
SafetyScoreSnapshot score({
  List<String> reasons = allClear,
}) =>
    SafetyScoreSnapshot(
      score: 82, risk: 'low', updatedAtMs: now.subtract(const Duration(minutes: 5)).millisecondsSinceEpoch,
      source: ScoreSource.online, lat: 26.9, lon: 75.8, reasons: reasons, areaName: 'MI Road');
GuardianStatus status({bool enabled = true, bool? running, String? blocked}) => GuardianStatus(
    enabled: enabled, running: running ?? enabled, scannerEnabled: true, scannerActive: enabled, blockedReason: blocked);

/// What the server says about the score; tests finish (or fail) it when they want.
late Completer<Map<String, dynamic>> details;

Future<List<String>> pump(WidgetTester t,
    {SafetyScoreSnapshot? s, GuardianStatus? g, bool refreshing = false, bool loading = false, double below = 0}) async {
  final calls = <String>[];
  details = Completer();
  await t.pumpWidget(MaterialApp(
    theme: buildTheme(Brightness.dark),
    home: Scaffold(
      body: SingleChildScrollView(
        padding: EdgeInsets.only(bottom: below),
        child: SafetyCard(
          score: s,
          status: g,
          now: now,
          loading: loading,
          refreshing: refreshing,
          onRefresh: () async => calls.add('refresh'),
          onProtection: (on) async => calls.add(on ? 'resume' : 'pause'),
          loadDetails: () {
            calls.add('details');
            return details.future;
          },
          onFix: (fix) => calls.add('fix ${fix.name}'),
        ),
      ),
    ),
  ));
  return calls;
}

final Finder skeleton = find.byWidgetPredicate((w) => w is Skeletonizer);

const serverDetails = {
  'health_reasons': ['Air quality is moderate today', 'Environmental and health factors are optimal'],
  'geofence_reasons': ['Crowded market 300 m north after 9 pm'],
  'overall_recommendations': ['Keep to the main road after dark'],
};

void main() {
  testWidgets('the score, what it means, where, how fresh, and how it was scored', (t) async {
    await pump(t, s: score(), g: status());
    await t.pumpAndSettle();
    expect(find.text('82'), findsOneWidget);
    expect(find.text('Moderate risk'), findsOneWidget);
    expect(find.text('MI Road'), findsOneWidget);
    expect(find.text('Updated 5 min ago'), findsOneWidget);
    expect(find.text('Online'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Safety score 82 out of 100')), findsOneWidget);
  });

  testWidgets('protection running needs no chip, and there is no risk scale', (t) async {
    await pump(t, s: score(), g: status());
    await t.pumpAndSettle();
    expect(find.text('Protection on'), findsNothing);
    expect(find.text('Medium'), findsNothing);
    expect(find.text('High'), findsNothing);
  });

  testWidgets('closed, the reasons are tiles, not sentences', (t) async {
    final calls = await pump(t, s: score(), g: status());
    await t.pumpAndSettle();
    for (final word in ['Zones', 'Clear', 'Health', 'Good']) {
      expect(find.text(word), findsOneWidget);
    }
    expect(find.text('No active danger zones detected at this location'), findsNothing);
    expect(find.text('Environmental and health factors are optimal'), findsNothing);
    expect(find.bySemanticsLabel(RegExp('Zones: Clear')), findsOneWidget);
    expect(calls, isEmpty, reason: 'details load only when asked for');
  });

  group('why this score opens in the card', () {
    testWidgets('a tap on the card turns the tiles into written reasons, then adds what the server found',
        (t) async {
      final calls = await pump(t, s: score(), g: status());
      await t.pumpAndSettle();
      await t.tap(find.text('Moderate risk'));
      await t.pump(const Duration(milliseconds: 400));
      expect(find.text('No active danger zones detected at this location'), findsOneWidget);
      expect(find.text('Environmental and health factors are optimal'), findsOneWidget);
      expect(calls, ['details']);
      details.complete(serverDetails);
      await t.pumpAndSettle();
      expect(find.text('Air quality is moderate today'), findsOneWidget, reason: 'under Health');
      expect(find.text('Crowded market 300 m north after 9 pm'), findsOneWidget, reason: 'under Zones');
      expect(find.text('Keep to the main road after dark'), findsOneWidget);
      for (final title in ['Zones', 'Health', 'What to do']) {
        expect(find.text(title), findsOneWidget, reason: 'one section each, the tiles gone');
      }
      expect(find.bySemanticsLabel(RegExp('Show less')), findsOneWidget);
    });

    testWidgets('while it loads, a skeleton in its place', (t) async {
      await pump(t, s: score(), g: status());
      await t.pumpAndSettle();
      await t.tap(find.text('Why this score'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(skeleton, findsOneWidget);
      details.complete(serverDetails);
      await t.pumpAndSettle();
      expect(skeleton, findsNothing);
    });

    testWidgets('a tap anywhere on the opened card closes it, even on the reasons', (t) async {
      await pump(t, s: score(), g: status());
      await t.pumpAndSettle();
      await t.tap(find.text('Moderate risk'));
      details.complete(serverDetails);
      await t.pumpAndSettle();
      await t.tap(find.text('Keep to the main road after dark'));
      await t.pumpAndSettle();
      expect(find.text('Keep to the main road after dark'), findsNothing);
      expect(find.text('Clear'), findsOneWidget, reason: 'closed: the tiles are back');
    });

    testWidgets('read to its end and closed, it is in view again, not above the screen', (t) async {
      await pump(t, s: score(), g: status(), below: 3000);
      await t.pumpAndSettle();
      await t.tap(find.text('Why this score'));
      details.complete(serverDetails);
      await t.pumpAndSettle();
      await t.drag(find.byType(SafetyCard), const Offset(0, -400));
      await t.pumpAndSettle();
      expect(t.getRect(find.byType(SafetyCard)).top, lessThan(-300));
      await t.tap(find.text('Show less'));
      await t.pumpAndSettle();
      expect(t.getRect(find.byType(SafetyCard)).top, greaterThanOrEqualTo(0));
      expect(find.text('82').hitTestable(), findsOneWidget);
    });

    testWidgets('a tap beside the buttons at the bottom opens and closes it too', (t) async {
      await pump(t, s: score(), g: status());
      await t.pumpAndSettle();
      final refresh = t.getRect(find.text('Refresh'));
      final why = t.getRect(find.text('Why this score'));
      final between = Offset((refresh.right + why.left) / 2, refresh.center.dy);
      await t.tapAt(between);
      details.complete(serverDetails);
      await t.pumpAndSettle();
      expect(find.text('Show less'), findsOneWidget);
      await t.tapAt(between);
      await t.pumpAndSettle();
      expect(find.text('Why this score'), findsOneWidget);
    });

    testWidgets('closing and opening again does not load it twice', (t) async {
      final calls = await pump(t, s: score(), g: status());
      await t.pumpAndSettle();
      await t.tap(find.text('Why this score'));
      details.complete(serverDetails);
      await t.pumpAndSettle();
      await t.tap(find.text('Show less'));
      await t.pumpAndSettle();
      expect(find.text('No active danger zones detected at this location'), findsNothing);
      expect(find.text('Air quality is moderate today'), findsNothing);
      expect(find.text('Clear'), findsOneWidget, reason: 'the tiles are back');
      await t.tap(find.text('Why this score'));
      await t.pumpAndSettle();
      expect(find.text('Air quality is moderate today'), findsOneWidget);
      expect(calls, ['details']);
    });

    testWidgets('no connection: says so in the card, and tries again', (t) async {
      final calls = await pump(t, s: score(), g: status());
      await t.pumpAndSettle();
      await t.tap(find.text('Why this score'));
      details.completeError(Exception('offline'));
      await t.pumpAndSettle();
      expect(find.text('Could not load the details'), findsOneWidget);
      expect(find.text('No active danger zones detected at this location'), findsOneWidget,
          reason: 'the reasons on the phone still show');
      details = Completer()..complete(serverDetails);
      await t.tap(find.text('Try again'));
      await t.pumpAndSettle();
      expect(find.text('Air quality is moderate today'), findsOneWidget);
      expect(calls, ['details', 'details']);
    });

    testWidgets('server notes read plainly, and what the card already says is not repeated', (t) async {
      await pump(t, s: score(), g: status());
      await t.pumpAndSettle();
      await t.tap(find.text('Why this score'));
      details.complete(const {
        'health_reasons': ['✅ Air quality is moderate today'],
        'geofence_reasons': ['✅ No active danger zones detected at this location'],
      });
      await t.pumpAndSettle();
      expect(find.text('Air quality is moderate today'), findsOneWidget);
      expect(find.text('No active danger zones detected at this location'), findsOneWidget, reason: 'once');
      expect(find.text('What to do'), findsNothing, reason: 'the server gave no advice');
    });

    testWidgets('nothing found for the area: says so rather than an empty space', (t) async {
      await pump(t, s: score(reasons: const ['No active danger zones detected at this location']), g: status());
      await t.pumpAndSettle();
      await t.tap(find.text('Why this score'));
      details.complete(const {});
      await t.pumpAndSettle();
      expect(find.text('No health concerns found for this area.'), findsOneWidget);
    });
  });

  testWidgets('before the first score arrives, a skeleton of the card', (t) async {
    await pump(t, g: status(), loading: true);
    await t.pump(const Duration(milliseconds: 300));
    expect(skeleton, findsOneWidget);
    expect(find.text('Checking your safety'), findsNothing);
  });

  testWidgets('location off: says so, and turns it on from the card', (t) async {
    final calls = await pump(t, s: score(), g: status(blocked: 'Location is off. Turn it on for live safety scores'));
    await t.pumpAndSettle();
    expect(find.textContaining('Location off · last known'), findsOneWidget);
    await t.tap(find.text('Turn on'));
    expect(calls, ['fix location']);
  });

  testWidgets('switched on but blocked: says what blocks it, with its fix', (t) async {
    final calls = await pump(t,
        s: score(),
        g: status(running: false, blocked: 'Allow location or nearby devices so Saarthi can protect you in the background'));
    await t.pumpAndSettle();
    await t.tap(find.text('Allow'));
    expect(calls, ['fix permissions']);
  });

  testWidgets('paused protection: says so, and one tap resumes it', (t) async {
    final calls = await pump(t, s: score(), g: status(enabled: false));
    await t.pumpAndSettle();
    expect(find.text('Protection is paused'), findsOneWidget);
    await t.tap(find.text('Resume'));
    expect(calls, ['resume']);
  });


  test('each problem the guardian reports has its fix', () {
    expect(scoreFix('Location is off. Turn it on for live safety scores'), ScoreFix.location);
    expect(scoreFix('Allow location or nearby devices so Saarthi can protect you in the background'), ScoreFix.permissions);
    expect(scoreFix('Saarthi could not start its protection. Open the app to restart it.'), ScoreFix.restart);
    expect(scoreFix('Open Saarthi to sign in again'), isNull);
  });

  testWidgets('no score yet: says what is happening, and Refresh is right there', (t) async {
    final calls = await pump(t, g: status());
    await t.pumpAndSettle();
    expect(find.text('Checking your safety'), findsOneWidget);
    await t.tap(find.text('Refresh'));
    expect(calls, ['refresh']);
  });

  testWidgets('while refreshing, it shows and cannot be started again', (t) async {
    final calls = await pump(t, s: score(), g: status(), refreshing: true);
    await t.pump(const Duration(milliseconds: 500));
    expect(find.byType(CircularProgressIndicator), findsWidgets);
    await t.tap(find.text('Refresh'), warnIfMissed: false);
    expect(calls, isEmpty);
  });

  group('the ring fades evenly from its start to its end', () {
    const stroke = 7.0, diameter = 76.0;
    final cap = (stroke / 2) / ((diameter - stroke) / 2);

    test('the fade starts at the top, under the start cap, so the cap is the lightest part', () {
      final g = ringGradient(0.5, stroke: stroke, diameter: diameter);
      expect(g.rotation, closeTo(-math.pi / 2 - cap, 1e-9));
    });

    test('it ends under the end cap: the darkest part is where the score reaches', () {
      final g = ringGradient(0.5, stroke: stroke, diameter: diameter);
      expect(g.span, closeTo(math.pi + 2 * cap, 1e-9));
    });

    test('nearly full, the fade still covers one turn and no more', () {
      expect(ringGradient(0.99, stroke: stroke, diameter: diameter).span, lessThanOrEqualTo(2 * math.pi));
    });
  });
}
