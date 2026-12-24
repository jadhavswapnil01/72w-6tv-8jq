import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:tourist_safety/features/map/map_spot.dart';
import 'package:tourist_safety/features/map/place_card.dart';
import 'package:tourist_safety/features/map/trip_roads.dart';
import 'package:tourist_safety/features/map/way_row.dart';
import 'package:tourist_safety/features/trips/trip_api.dart';
import 'package:tourist_safety/features/trips/trip_questions.dart';
import 'package:tourist_safety/utils/trip_dates.dart';

RoadLeg _leg(String mode, int metres, int seconds) => RoadLeg(
  line: const [LatLng(11.4, 76.7), LatLng(11.41, 76.71)],
  mode: mode,
  metres: metres,
  seconds: seconds,
);

void main() {
  test('road legs read as time and distance people say', () {
    expect(_leg('DRIVE', 7400, 1080).timeText, '18 min');
    expect(_leg('DRIVE', 7400, 1080).distanceText, '7.4 km');
    expect(_leg('DRIVE', 130000, 7500).timeText, '2 h 5 min');
    expect(_leg('WALK', 850, 600).distanceText, '850 m');
    expect(RoadLeg.kept(_leg('DRIVE', 100, 60).toKeep()).line.length, 2);
  });

  testWidgets('the stop card shows the way from here and lets the traveller pick how to go', (tester) async {
    String? picked;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlaceCard(
            spot: const MapSpot(at: LatLng(11.4, 76.73), name: 'Doddabetta Peak', city: 'Ooty'),
            trip: const StopPart(number: 2, when: 'Dec 22, 2026', phase: TripPhase.upcoming, score: 82),
            way: StopWay(drive: _leg('DRIVE', 7400, 1080), walk: _leg('WALK', 5200, 4000)),
            mode: 'DRIVE',
            onMode: (m) => picked = m,
            onClose: () {},
            onDirections: () {},
          ),
        ),
      ),
    );
    expect(find.text('Doddabetta Peak'), findsOneWidget);
    expect(find.text('18 min'), findsOneWidget);
    expect(find.text('7.4 km'), findsOneWidget);
    await tester.tap(find.text('1 h 7 min'));
    expect(picked, 'WALK');
    expect(find.widgetWithText(FilledButton, 'Directions'), findsOneWidget);
  });

  testWidgets('questions: a tap answers a choice, yes or no, and the answers are reported', (tester) async {
    TripAnswers? got;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: TripQuestions(
              questions: const [
                TripQuestion(id: 'start:2026-12-22', text: 'When do you want to start?', kind: 'choice', options: ['8:00 am', '9:00 am']),
                TripQuestion(id: 'q1', text: 'Is the stay booked?', kind: 'yes_no'),
              ],
              onChanged: (a) => got = a,
            ),
          ),
        ),
      ),
    );
    expect(find.text('0/2'), findsOneWidget);
    await tester.tap(find.text('9:00 am'));
    await tester.pump();
    await tester.tap(find.text('Yes'));
    await tester.pump();
    expect(got!.answers, {'start:2026-12-22': '9:00 am', 'q1': 'Yes'});
    await tester.tap(find.text('Yes'));          // tapping again takes the answer back
    await tester.pump();
    expect(got!.answers.keys, ['start:2026-12-22']);
  });
}
