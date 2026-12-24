// "Directions" anywhere in the app: our own map first, with a button to Google Maps there and Back to where one was.
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/app/routes.dart';
import 'package:tourist_safety/core/location/geo.dart';
import 'package:tourist_safety/features/map/shown_route.dart';
import 'package:tourist_safety/features/map/map_spot.dart';
import 'package:tourist_safety/features/map/place_card.dart';
import 'package:tourist_safety/features/map/way_row.dart';
import 'package:tourist_safety/features/map/trip_roads.dart';
import 'package:tourist_safety/features/map/way_on_map.dart';
import 'package:tourist_safety/features/map/zones_v2.dart';

/// Google's encoded polyline, the way the server sends a ring.
String encode(List<(double, double)> points) {
  final out = StringBuffer();
  var lat = 0, lng = 0;
  void put(int v) {
    var x = v < 0 ? ~(v << 1) : v << 1;
    while (x >= 0x20) {
      out.writeCharCode((0x20 | (x & 0x1f)) + 63);
      x >>= 5;
    }
    out.writeCharCode(x + 63);
  }

  for (final (a, b) in points) {
    final y = (a * 1e5).round(), x = (b * 1e5).round();
    put(y - lat);
    put(x - lng);
    (lat, lng) = (y, x);
  }
  return out.toString();
}

/// A square of [half] degrees around a point.
ZoneV2 zone(int id, double lat, double lng, double half, {String level = 'avoid', String kind = 'confirmed'}) => ZoneV2({
  'id': id,
  'kind': kind,
  'level': level,
  'title': 'Zone $id',
  'rings': [
    [
      encode([
        (lat - half, lng - half),
        (lat - half, lng + half),
        (lat + half, lng + half),
        (lat + half, lng - half),
        (lat - half, lng - half),
      ]),
    ],
  ],
});

GoRouter router(void Function(BuildContext context) directions) => GoRouter(
  initialLocation: Routes.home,
  routes: [
    for (final (path, text) in [(Routes.home, 'home'), (Routes.map, 'map')])
      GoRoute(
        path: path,
        pageBuilder: (_, _) => NoTransitionPage(key: const ValueKey('shell'), child: Scaffold(body: Text(text))),
      ),
    GoRoute(
      path: '/guide',
      builder: (context, _) => Scaffold(
        body: TextButton(
          onPressed: () => showModalBottomSheet<void>(
            context: context,
            builder: (context) => TextButton(onPressed: () => directions(context), child: const Text('Directions')),
          ),
          child: const Text('a place in the guide'),
        ),
      ),
    ),
  ],
);

void main() {
  tearDown(() {
    WayOnMap.asked.value = null;
    WayOnMap.forget();
    ShownRoute.current.value = null;
  });

  testWidgets('directions close the sheet, open our map, and Back returns to the guide', (tester) async {
    final r = router((context) => WayOnMap.show(context, 'Amber Fort', lat: 26.985, lng: 75.851, googleId: 'G1'));
    await tester.pumpWidget(MaterialApp.router(routerConfig: r));
    await tester.pumpAndSettle();
    r.push('/guide');
    await tester.pumpAndSettle();
    await tester.tap(find.text('a place in the guide'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Directions'));
    await tester.pumpAndSettle();

    expect(find.text('map'), findsOneWidget);
    expect(find.text('Directions'), findsNothing);
    expect(WayOnMap.asked.value?.spot?.at, const LatLng(26.985, 75.851));
    expect(WayOnMap.asked.value?.spot?.googleId, 'G1');

    expect(WayOnMap.goBack(), isTrue);
    await tester.pumpAndSettle();
    expect(find.text('a place in the guide'), findsOneWidget);
    // The page it was pushed on is still under it.
    r.pop();
    await tester.pumpAndSettle();
    expect(find.text('home'), findsOneWidget);
    expect(WayOnMap.goBack(), isFalse, reason: 'only once');
  });

  testWidgets('asked for on the map itself there is nowhere to go back to', (tester) async {
    late BuildContext onMap;
    final r = GoRouter(
      initialLocation: Routes.map,
      routes: [
        GoRoute(
          path: Routes.map,
          builder: (context, _) {
            onMap = context;
            return const Scaffold(body: Text('map'));
          },
        ),
      ],
    );
    await tester.pumpWidget(MaterialApp.router(routerConfig: r));
    await tester.pumpAndSettle();
    WayOnMap.show(onMap, 'the old mill');
    expect(WayOnMap.asked.value?.name, 'the old mill');
    expect(WayOnMap.asked.value?.spot, isNull, reason: 'the map looks it up');
    expect(WayOnMap.canGoBack, isFalse);
  });

  test('a zone on the way is told, also where a straight road has few points', () {
    const road = [LatLng(26.90, 75.80), LatLng(26.90, 75.90)];
    final small = zone(1, 26.90, 75.85, 0.001);
    expect(small.crossedBy(road), isTrue);
    expect(zone(2, 26.91, 75.85, 0.001).crossedBy(road), isFalse);
    expect(zoneOnWay(road, [zone(3, 26.90, 75.82, 0.002, level: 'caution'), small])?.id, 1, reason: 'the strongest');
    expect(zoneOnWay(road, [zone(4, 26.90, 75.85, 0.05, level: 'caution', kind: 'diffuse')]), isNull);
    expect(zoneOnWay(const [], [small]), isNull);
  });

  test('which way it lies', () {
    expect(compassWord(26.9, 75.8, 27.0, 75.8), 'north');
    expect(compassWord(26.9, 75.8, 26.9, 75.9), 'east');
    expect(compassWord(26.9, 75.8, 26.8, 75.7), 'south-west');
  });

  test('the places of a day follow the roads once they are known', () {
    final day = ShownRoute.day('Day in Jaipur', const [
      RouteStop(LatLng(26.90, 75.80), 'A'),
      RouteStop(LatLng(26.91, 75.81), 'B'),
      RouteStop(LatLng(26.92, 75.82), 'C'),
    ]);
    expect((day.line.length, day.minutes, day.destination.name), (3, null, 'C'));
    const leg = RoadLeg(
      line: [LatLng(26.90, 75.80), LatLng(26.905, 75.80), LatLng(26.91, 75.81)],
      mode: 'DRIVE',
      metres: 2000,
      seconds: 600,
    );
    expect(day.onRoads(const [leg, null]).minutes, isNull, reason: 'a total only when every road is known');
    expect(day.onRoads(const [leg, null]).line.length, 5);
    final all = day.onRoads(const [leg, leg]);
    expect((all.minutes, all.km), (20, 4.0));
  });

  Widget card({required bool forWay, required bool back, MapSpot? spot, ZoneV2? risk, StopWay? way}) => MaterialApp(
    home: Scaffold(
      body: Align(
        alignment: Alignment.bottomCenter,
        child: PlaceCard(
          spot: spot ?? const MapSpot(at: LatLng(26.985, 75.851), name: 'Amber Fort', city: 'Jaipur'),
          way:
              way ??
              const StopWay(
                drive: RoadLeg(
                  line: [LatLng(26.9, 75.8), LatLng(26.985, 75.851)],
                  mode: 'DRIVE',
                  metres: 11000,
                  seconds: 1500,
                ),
              ),
          mode: 'DRIVE',
          onMode: (_) {},
          onClose: () {},
          onAdd: () {},
          onRemind: () {},
          onAsk: () {},
          risk: risk,
          forWay: forWay,
          back: back,
        ),
      ),
    ),
  );

  testWidgets('the card of a way leads on to Google Maps, says what is risky, and goes back', (tester) async {
    await tester.pumpWidget(card(forWay: true, back: true, risk: zone(7, 26.95, 75.83, 0.01)));
    expect(find.widgetWithText(FilledButton, 'Open in Google Maps'), findsOneWidget);
    expect(find.text('25 min'), findsOneWidget);
    expect(find.textContaining('On the way, avoid if you can'), findsOneWidget);
    expect(find.text('Add to trip'), findsOneWidget);
    expect(find.byTooltip('Back'), findsOneWidget);

    await tester.pumpWidget(card(forWay: false, back: false));
    expect(find.widgetWithText(FilledButton, 'Add to trip'), findsOneWidget);
    expect(find.byTooltip('Close'), findsOneWidget);
  });

  testWidgets('to somebody who needs help: only the way, also without a connection', (tester) async {
    await tester.pumpWidget(
      card(
        forWay: true,
        back: true,
        spot: const MapSpot(at: LatLng(18.52, 73.85), name: 'Asha needs help', person: true),
        way: const StopWay(crow: '1.2 km north-east'),
      ),
    );
    expect(find.text('No connection for the road. It lies 1.2 km north-east of you'), findsOneWidget);
    expect(find.text('Open in Google Maps'), findsOneWidget);
    expect(find.text('Add to trip'), findsNothing);
    expect(find.text('Remind me'), findsNothing);
  });
}
