import 'package:flutter_edge_ai/flutter_edge_ai.dart' show FunctionCallResponse;
import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/ai/assistant/assistant_prefs.dart';
import 'package:tourist_safety/features/ai/assistant/assistant_tool_data.dart';
import 'package:tourist_safety/features/ai/assistant/assistant_tools.dart';
import 'package:tourist_safety/features/ai/assistant/local_llm.dart';
import 'package:tourist_safety/features/guide/city_pack.dart';
import 'package:tourist_safety/features/trips/trip_api.dart';

void main() {
  final dialed = <String>[];
  final tools = AssistantTools(
    ToolHost(
      searchGuide: (q) async => q == 'nothing' ? [] : ['Ruby Hall is a hospital.'],
      currentCity: () async => 'Pune',
      dial: (n) async {
        dialed.add(n);
        return true;
      },
      openMap: (d) async => true,
    ),
  );
  FunctionCallResponse call(String name, Map<String, dynamic> args) => FunctionCallResponse(name: name, args: args);

  test('only listed emergency numbers get a call card, and only a tap dials', () async {
    expect((await tools.run(call('call_emergency_number', {'number': '9876543210'})))['error'], isNotNull);
    final outcome = await tools.execute(call('call_emergency_number', {'number': '112'}));
    expect(outcome.card!.actionLabel, 'Call');
    expect(dialed, isEmpty, reason: 'nothing is dialed until the traveller taps');
    await outcome.card!.action();
    expect(dialed, ['112']);
  });

  test('a lookup returns passages, or says the guide has nothing', () async {
    expect((await tools.run(call('search_city_guide', {'query': 'hospital'})))['passages'], isNotEmpty);
    expect((await tools.run(call('search_city_guide', {'query': 'nothing'})))['result'], contains('nothing'));
    expect((await tools.run(call('search_city_guide', {'query': ' '})))['error'], isNotNull);
  });

  test('an unknown tool comes back as an error the model can read', () async {
    expect((await tools.run(call('delete_everything', {})))['error'], contains('Unknown'));
  });

  test('a shown run leaves a finished step for the traveller', () async {
    ToolActivity.instance.begin();
    await tools.runShown(call('get_current_city', {}));
    final step = ToolActivity.instance.steps.value.single;
    expect(step.done, isTrue);
    expect(step.label, 'Checked where you are');
  });

  test('answer length follows the style, and a reasoning model keeps its room', () {
    expect(answerBudget(400, AnswerStyle.brief), 160);
    expect(answerBudget(400, AnswerStyle.balanced), 400);
    expect(answerBudget(400, AnswerStyle.detailed), 600);
    expect(answerBudget(400, AnswerStyle.brief, thinking: true), 400);
  });

  group('offline tools', () {
    final now = DateTime(2026, 12, 21, 9, 0);
    final pack = CityPack.fromJson({
      'city': {'id': 7, 'name': 'Ooty', 'bbox': [76.6, 11.3, 76.8, 11.5], 'lat': 11.41, 'lng': 76.70},
      'places': [
        {'id': 41, 'name': 'Government Botanical Garden', 'category': 'park', 'lat': 11.418, 'lng': 76.711},
        {'id': 42, 'name': 'Stone House', 'category': 'heritage', 'lat': 11.409, 'lng': 76.699},
      ],
      'services': [
        {'id': 1, 'name': 'Far Clinic', 'category': 'clinic', 'lat': 11.45, 'lng': 76.75},
        {'id': 2, 'name': 'Government Hospital', 'category': 'hospital', 'lat': 11.412, 'lng': 76.703,
         'hours': '24/7', 'emergency': 'yes', 'phone': '+91 423 244 2212; +91 423 244 0000'},
        {'id': 3, 'name': 'B1 Police Station', 'category': 'police', 'lat': 11.410, 'lng': 76.700},
      ],
    });
    final opened = <String>[];
    final reminded = <DateTime?>[];
    final tools = AssistantTools(
      ToolHost(
        now: () => now,
        currentCity: () async => 'Ooty',
        position: () async => (lat: 11.410, lng: 76.701),
        packs: () async => [pack],
        tour: (id, p) async => null,
        tripNotes: () async => null,
        trip: () async => TripView.fromJson({
          'plan': {
            'items': [
              {'id': 'a', 'kind': 'travel', 'mode': 'train', 'number': '56136', 'carrier': 'Nilgiri Mountain Railway',
               'from': {'name': 'Mettupalayam'}, 'to': {'name': 'Ooty', 'city': 'Ooty'},
               'start': '2026-12-21T07:10', 'end': '2026-12-21T12:00', 'seat': 'C1 12'},
              {'id': 'b', 'kind': 'visit', 'place': {'name': 'Botanical Garden', 'city': 'Ooty'}, 'start': '2026-12-21T15:00'},
              {'id': 'c', 'kind': 'travel', 'mode': 'own_car', 'from': {'name': 'Ooty'}, 'to': {'name': 'Coonoor'},
               'start': '2026-12-22T10:00'},
              {'id': 'old', 'kind': 'visit', 'place': {'name': 'Yesterday'}, 'start': '2026-12-19T10:00'},
            ],
          },
        }),
        contacts: () async => [
          (name: 'Asha', relationship: 'Mother', phone: '+919800000001'),
          (name: 'Ravi', relationship: 'Friend', phone: '+919800000002'),
        ],
        open: (route, {extra}) async => opened.add(route),
        route: (screen, {city}) async => screen == 'trip' ? '/trip' : null,
        remind: (when, note) async {
          reminded.add(when);
          return true;
        },
      ),
    );

    test('a question is offered the few tools it needs', () {
      List<String> names(String q, {bool compact = false}) =>
          [for (final t in AssistantTools.pick(q, compact: compact)) t.name];
      expect(names('where is the nearest hospital'), containsAll(['find_help_nearby', 'call_emergency_number']));
      expect(names('when is my train tomorrow'), contains('get_my_trip'));
      expect(names('show me around this museum'), contains('guide_me'));
      expect(names('remind me in 20 minutes to take medicine'), contains('set_reminder'));
      expect(names('call my mom'), contains('call_my_contact'));
      expect(names('hello'), contains('search_city_guide'));
      expect(names('where is the nearest hospital, is it safe at night', compact: true).length, lessThanOrEqualTo(5));
    });

    test('the trip reads as lines with times, ways of travel and what is next', () async {
      final r = await tools.run(call('get_my_trip', {}));
      final plan = (r['plan'] as List).cast<String>();
      expect(plan, hasLength(3), reason: 'what ended before today is left out');
      expect(plan.first, contains('by train'));
      expect(plan.first, contains('arrives 12:00 pm'));
      expect(plan.last, contains('their own vehicle'));
      expect(r['next'], contains('under way now'));
    });

    test('the nearest hospital comes from the city guide, with Go and Call', () async {
      final o = await tools.execute(call('find_help_nearby', {'kind': 'hospital'}));
      expect((o.result['nearest'] as List).first, startsWith('Government Hospital'));
      expect(o.card!.second, isNotNull, reason: 'the hospital has a phone number');
      expect((await tools.run(call('find_help_nearby', {'kind': 'casino'})))['error'], isNotNull);
    });

    test('a guide question finds the sight by name or by where the traveller stands', () async {
      final named = await tools.execute(call('guide_me', {'place': 'botanical gardens'}));
      expect(named.result['place'], 'Government Botanical Garden');
      expect(named.card!.actionLabel, 'Prepare', reason: 'no tour is on the phone yet');
      final here = await tools.run(call('guide_me', {}));
      expect(here['place'], 'Stone House');
    });

    test('contacts match by relation, and reminders take the time asked', () async {
      final mom = await tools.execute(call('call_my_contact', {'who': 'mom'}));
      expect(mom.cards.single.title, 'Asha');
      final r = await tools.execute(call('set_reminder', {'note': 'Toy train', 'time': '7:30 pm'}));
      expect(r.card!.title, 'Remind me 7:30 pm');
      await r.card!.action();
      expect(reminded.single, DateTime(2026, 12, 21, 19, 30));
      expect(reminderTime(now, time: '08:00'), DateTime(2026, 12, 22, 8, 0), reason: 'a passed time means tomorrow');
      expect(reminderTime(now, minutes: 20), now.add(const Duration(minutes: 20)));
      final screen = await tools.execute(call('open_app_screen', {'screen': 'trip'}));
      await screen.card!.action();
      expect(opened, ['/trip']);
    });
  });
}
