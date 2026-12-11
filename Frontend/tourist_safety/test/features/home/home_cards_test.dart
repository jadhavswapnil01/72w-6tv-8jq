import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/app/theme/app_theme.dart';
import 'package:tourist_safety/features/home/medical_card.dart';
import 'package:tourist_safety/features/home/quick_actions.dart';
import 'package:tourist_safety/features/home/smart_actions.dart';
import 'package:tourist_safety/features/medical/medical_records_store.dart';

Future<void> pump(WidgetTester t, Widget child) async {
  await t.pumpWidget(MaterialApp(theme: buildTheme(Brightness.dark), home: Scaffold(body: ListView(children: [child]))));
  await t.pump(const Duration(milliseconds: 300));
}

void main() {
  group('quick actions', () {
    const reply = HomeAction(HomeActionKind.replyChat, 'Reply to Ravi', target: 'd-1', badge: 3);
    const share = HomeAction(HomeActionKind.shareLocation, 'Share location');
    const tools = [
      HomeAction(HomeActionKind.call112, 'Call 112'),
      share,
      HomeAction(HomeActionKind.askSaarthi, 'Ask Saarthi'),
    ];

    testWidgets('each action says what it does and does it', (t) async {
      final done = <HomeActionKind>[];
      await pump(t, QuickActions(actions: const [reply, ...tools], onAction: (a) async => done.add(a.kind)));
      for (final label in ['Reply to Ravi', 'Call 112', 'Share location', 'Ask Saarthi']) {
        await t.tap(find.text(label));
        await t.pump();
      }
      expect(done, [HomeActionKind.replyChat, HomeActionKind.call112, HomeActionKind.shareLocation, HomeActionKind.askSaarthi]);
    });

    testWidgets('a count shows on the action it belongs to', (t) async {
      await pump(t, QuickActions(actions: const [reply, ...tools], onAction: (_) async {}));
      expect(find.text('3'), findsOneWidget);
      expect(find.bySemanticsLabel('Reply to Ravi, 3 new'), findsOneWidget);
    });

    testWidgets('every action is a full-size touch target', (t) async {
      await pump(t, QuickActions(actions: const [reply, ...tools], onAction: (_) async {}));
      for (final label in ['Reply to Ravi', 'Call 112', 'Share location', 'Ask Saarthi']) {
        final size = t.getSize(find.ancestor(of: find.text(label), matching: find.byType(InkWell)).first);
        expect(size.height, greaterThanOrEqualTo(48), reason: label);
        expect(size.width, greaterThanOrEqualTo(48), reason: label);
      }
    });

    testWidgets('while an action is working, it shows and is not started twice', (t) async {
      var shares = 0;
      final gate = Completer<void>();
      await pump(
        t,
        QuickActions(
          actions: tools,
          onAction: (a) {
            if (a.kind != HomeActionKind.shareLocation) return Future.value();
            shares++;
            return gate.future;
          },
        ),
      );
      await t.tap(find.text('Share location'));
      await t.pump();
      await t.tap(find.text('Share location'));
      await t.pump();
      expect(shares, 1);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      gate.complete();
      await t.pump();
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });
  });

  group('medical card', () {
    testWidgets('with none yet, it says what to add and offers to add it', (t) async {
      var added = 0;
      await pump(
        t,
        MedicalCard(
          state: const MedicalRecordsState(records: []),
          onOpen: () {},
          onAdd: () => added++,
          onShare: () {},
          onRetry: () {},
        ),
      );
      expect(find.text('Medical records'), findsOneWidget);
      expect(find.textContaining('first responders'), findsOneWidget);
      expect(find.text('Share'), findsNothing, reason: 'nothing to share yet');
      await t.tap(find.text('Add'));
      expect(added, 1);
    });

    testWidgets('with records, it counts them and how many are analyzed', (t) async {
      final opened = <String>[];
      await pump(
        t,
        MedicalCard(
          state: const MedicalRecordsState(
            records: [
              {'has_analysis': true},
              {'has_analysis': false},
            ],
          ),
          onOpen: () => opened.add('open'),
          onAdd: () {},
          onShare: () => opened.add('share'),
          onRetry: () {},
        ),
      );
      expect(find.text('2 documents · 1 analyzed'), findsOneWidget);
      await t.tap(find.text('Share'));
      await t.tap(find.text('Medical records'));
      expect(opened, ['share', 'open']);
    });

    testWidgets('one record reads in the singular', (t) async {
      await pump(
        t,
        MedicalCard(
          state: const MedicalRecordsState(records: [{'has_analysis': true}]),
          onOpen: () {},
          onAdd: () {},
          onShare: () {},
          onRetry: () {},
        ),
      );
      expect(find.text('1 document · analyzed'), findsOneWidget);
    });
  });

  test('a shared location is a map link anyone can open', () {
    expect(locationShareText(18.52043, 73.85674),
        'My location, shared from Saarthi: https://maps.google.com/?q=18.52043,73.85674');
  });
}
