// The itinerary sheet of the map with an invented trip.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/features/map/journey_sheet.dart';
import 'package:tourist_safety/features/trips/trip_api.dart';
import 'package:tourist_safety/features/trips/trip_changes.dart';
import 'package:tourist_safety/features/trips/trip_plan.dart';
import 'shot_lib.dart';

TripSpot s(String n, String c, [bool placed = true]) =>
    TripSpot(name: n, city: c, lat: placed ? 9.9 : null, lng: placed ? 76.2 : null);

void main() {
  testWidgets('shots', (t) async {
    await loadFonts(t);
    addTearDown(t.view.reset);
    final now = DateTime(2026, 12, 23, 10, 20);
    final plan = TripPlan(
      title: 'Kochi and Munnar',
      items: [
        TripItem(
          id: '1',
          kind: ItemKind.travel,
          mode: TravelMode.train,
          number: '12345',
          from: s('Kottayam', 'Kottayam'),
          to: s('Ernakulam Jn', 'Kochi'),
          start: '2026-12-21T07:05',
          end: '2026-12-21T14:20',
          status: 'confirmed',
        ),
        TripItem(
          id: '2',
          kind: ItemKind.stay,
          place: s('Sea Breeze Homestay', 'Kochi'),
          start: '2026-12-21T15:00',
          end: '2026-12-24T10:00',
        ),
        TripItem(id: '3', kind: ItemKind.visit, place: s('Marine Drive', 'Kochi'), start: '2026-12-22'),
        TripItem(
          id: '4',
          kind: ItemKind.visit,
          place: s('Dutch Cemetery', 'Kochi'),
          start: '2026-12-23T08:00',
          end: '2026-12-23T09:00',
        ),
        TripItem(
          id: '5',
          kind: ItemKind.visit,
          place: s('Fort Kochi Beach', 'Kochi'),
          start: '2026-12-23T09:30',
          end: '2026-12-23T11:30',
        ),
        TripItem(id: '6', kind: ItemKind.visit, place: s('Mattancherry Palace', 'Kochi'), start: '2026-12-23T13:00'),
        TripItem(
          id: '7',
          kind: ItemKind.visit,
          place: s('Kathakali evening show at the cultural centre', 'Kochi', false),
          start: '2026-12-23T18:00',
          end: '2026-12-23T19:30',
        ),
        TripItem(
          id: '8',
          kind: ItemKind.travel,
          mode: TravelMode.bus,
          from: s('Aluva bus stand', 'Aluva'),
          to: s('Munnar bus stand', 'Munnar'),
          start: '2026-12-24T11:15',
          end: '2026-12-24T15:45',
          seat: 'Seat 14',
          status: 'waitlist',
        ),
        TripItem(
          id: '9',
          kind: ItemKind.stay,
          place: s('Tea Valley Rooms', 'Munnar'),
          start: '2026-12-24',
          end: '2026-12-26',
        ),
        TripItem(
          id: '10',
          kind: ItemKind.visit,
          place: s('Eravikulam National Park', 'Munnar'),
          start: '2026-12-25T08:00',
        ),
        TripItem(id: '11', kind: ItemKind.visit, place: s('Lakkam waterfall', 'Munnar')),
      ],
    );
    final view = TripView(
      plan: plan,
      suggestions: [
        TripSuggestion(item: '10', kind: 'ticket', icon: 'ticket', title: 'Book the entry early', line: '', warn: true),
      ],
    );
    final numbers = {for (final (i, it) in plan.items.where((i) => i.spot?.placed ?? false).indexed) it.id: i + 1};
    Widget page(Widget c) => Scaffold(
      backgroundColor: const Color(0xFFDDE5DD),
      body: Stack(children: [Positioned.fill(child: c)]),
    );
    JourneySheet sheet(TripView? v, {DateTime? at, ClearedTrip? cleared, double max = .9}) => JourneySheet(
      view: v,
      numbers: numbers,
      now: at ?? now,
      maxSize: max,
      cleared: cleared,
      onOpen: (_) {},
      onMark: (_, _) {},
      onFace: (_, _) {},
      onDay: (_) {},
      onAdd: () {},
      onImport: () {},
      onPage: (_) {},
      onClear: () async {},
      onClose: () {},
      onBringBack: () async {},
    );
    Future<void> up() async {
      await t.drag(find.text('Kochi and Munnar'), const Offset(0, -420));
      await t.pump(const Duration(milliseconds: 600));
    }

    await shot(t, 'j1_l', page(sheet(view)));
    await shot(t, 'j2_l', page(sheet(view)), then: up);
    await shot(t, 'j2_d', page(sheet(view)), then: up, b: Brightness.dark);
    await shot(
      t,
      'j3_l',
      page(sheet(view)),
      then: () async {
        await up();
        await t.drag(find.text('Fort Kochi Beach').last, const Offset(0, -900));
        await t.pump(const Duration(milliseconds: 900));
      },
    );
    await shot(t, 'j4_l', page(sheet(const TripView(plan: TripPlan()), cleared: ClearedTrip(plan, now))));
    await shot(t, 'j5_d', page(sheet(null)), b: Brightness.dark);
  });
}
