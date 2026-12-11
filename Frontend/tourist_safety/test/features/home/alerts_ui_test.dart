import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/app/theme/app_theme.dart';
import 'package:tourist_safety/core/net/connectivity_service.dart';
import 'package:tourist_safety/features/home/alert_detail_screen.dart';
import 'package:tourist_safety/features/home/alerts_carousel.dart';
import 'package:tourist_safety/features/home/home_alerts.dart';
import 'package:tourist_safety/providers/sse_providers.dart';

HomeAlert alert(String id, {AlertLevel level = AlertLevel.high, bool authority = false}) => HomeAlert(
    id: id, title: 'Alert $id', summary: 'Summary $id', level: level, fromAuthority: authority, category: 'crime',
    city: 'jaipur', radius: 300, issued: DateTime.utc(2026, 12, 3, 4, 30));

Widget host(Widget child) => MaterialApp(theme: buildTheme(Brightness.dark), home: Scaffold(body: child));

/// A whole screen (its top bar reads the network state).
Widget screen(Widget child) => ProviderScope(
      overrides: [netStateProvider.overrideWith((ref) => Stream.value(NetState.initial))],
      child: MaterialApp(theme: buildTheme(Brightness.dark), home: child),
    );

void main() {
  group('carousel', () {
    testWidgets('one alert per page, its seriousness in words, and a tap opens it', (t) async {
      final opened = <String>[];
      await t.pumpWidget(host(AlertsCarousel(alerts: [alert('a'), alert('b', level: AlertLevel.medium)], onOpen: opened.add)));
      expect(find.text('Alert a'), findsOneWidget);
      expect(find.text('High risk'), findsOneWidget);
      expect(find.text('1 of 2'), findsOneWidget);
      await t.tap(find.text('Alert a'));
      expect(opened, ['a']);
      await t.fling(find.byType(PageView), const Offset(-500, 0), 1500);
      await t.pumpAndSettle();
      expect(find.text('2 of 2'), findsOneWidget);
      expect(find.text('Caution'), findsOneWidget);
    });

    testWidgets('one card is 92 high', (t) async {
      await t.pumpWidget(host(AlertsCarousel(alerts: [alert('a')], onOpen: (_) {})));
      expect(t.getSize(find.byType(PageView)).height, 92);
    });

    testWidgets('nothing active says so calmly instead of inventing alerts', (t) async {
      await t.pumpWidget(host(AlertsCarousel(alerts: const [], onOpen: (_) {})));
      expect(find.text('No alerts near you right now'), findsOneWidget);
    });

    testWidgets('still loading shows a placeholder card, not an empty message', (t) async {
      await t.pumpWidget(host(AlertsCarousel(alerts: null, onOpen: (_) {})));
      expect(find.text('No alerts near you right now'), findsNothing);
      expect(find.byKey(const ValueKey('alerts-loading')), findsOneWidget);
    });
  });

  group('detail', () {
    testWidgets('says who issued it, what to know, where and when', (t) async {
      await t.pumpWidget(screen(AlertDetailScreen(alertId: 'a', load: (_) async => alert('a', authority: true), now: () => DateTime.utc(2026, 12, 3, 6)),
      ));
      await t.pumpAndSettle();
      expect(find.text('Alert a'), findsWidgets);
      expect(find.text('High risk'), findsOneWidget);
      expect(find.text('Issued by the local authority'), findsOneWidget);
      expect(find.text('Summary a'), findsOneWidget);
      expect(find.text('Jaipur'), findsOneWidget);
      expect(find.text('About 300 m around the spot'), findsOneWidget);
      expect(find.text('Show on map'), findsOneWidget);
    });

    testWidgets('an alert that has gone says it has ended', (t) async {
      await t.pumpWidget(screen(AlertDetailScreen(alertId: 'gone', load: (_) async => null),
      ));
      await t.pumpAndSettle();
      expect(find.text('This alert has ended'), findsOneWidget);
    });
  });
}
