// A near me answer and a question with buttons.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tourist_safety/app/shell/shell_tabs.dart';
import 'package:tourist_safety/features/ai/assistant/assistant_models.dart';
import 'package:tourist_safety/features/ai/assistant/assistant_router.dart';
import 'package:tourist_safety/features/ai/assistant/assistant_screen.dart';
import 'package:tourist_safety/features/ai/assistant/assistant_store.dart';
import 'package:tourist_safety/features/ai/assistant/assistant_tools.dart';
import 'package:tourist_safety/main_screen.dart';
import 'shot_lib.dart';

Future<void> fill(WidgetTester t, List<(String, String, List<Map<String, Object?>>, String?, List<String>)> turns) => t
    .runAsync(() async {
      final store = AssistantStore.instance;
      await store.clearAll();
      final c = await store.createConversation(title: 'Test');
      var at = DateTime.now().millisecondsSinceEpoch - 100000;
      for (final (i, (role, text, cards, depth, shared)) in turns.indexed) {
        await store.save(
          AssistantMessage(
            id: 'm$i',
            conversationId: c,
            role: role == 'me' ? AssistantRole.user : AssistantRole.assistant,
            text: text,
            cards: cards,
            depth: depth,
            shared: shared,
            steps: role == 'me' ? const [] : [ToolStep('Looked at your trip')..done = true],
            createdAt: at += 1000,
          ),
        );
      }
    })
    .then((_) {});

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });
  testWidgets('shots', (t) async {
    await loadFonts(t);
    addTearDown(t.view.reset);
    MainShell.currentTab.value = ShellTabs.home;
    final list = {
      'type': 'place_list',
      'title': 'Medical shops',
      'kind': 'pharmacy',
      'credit': 'Google Maps',
      'items': [
        {
          'name': 'City Medicals',
          'lat': 9.97,
          'lng': 76.28,
          'distance_m': 180,
          'walk_min': 3,
          'open_now': true,
          'closes': '2026-12-23T22:30:00',
          'phone': '+91 484 000 0000',
          'rating': 4.4,
          'ratings': 120,
          'icon': 'local_pharmacy',
        },
        {
          'name': 'Station Road Pharmacy and General Stores',
          'lat': 9.971,
          'lng': 76.281,
          'distance_m': 420,
          'walk_min': 6,
          'open_now': true,
          'closes': '2026-12-23T21:00:00',
          'rating': 4.1,
          'ratings': 33,
        },
        {'name': 'Night Medicals', 'lat': 9.975, 'lng': 76.283, 'distance_m': 900, 'walk_min': 12, 'hours': '24/7'},
      ],
    };
    await fill(t, [
      ('me', 'Is there a medical shop near me?', const [], null, const []),
      (
        'it',
        'City Medicals is the nearest: 180 m, open until 10:30 pm.',
        [list],
        'short',
        const ['precise location', 'trip plans'],
      ),
    ]);
    await shot(t, 'chat_near', const Scaffold(body: AssistantScreen()));
    final ask = {
      'type': 'ask',
      'question': 'Which train are you taking to Ernakulam?',
      'options': [
        {'label': 'Share the ticket', 'do': 'share_ticket'},
        {
          'label': 'Add it by hand',
          'do': 'add_trip_item',
          'params': {'kind': 'travel', 'to': 'Ernakulam'},
        },
        {'label': 'Not booked yet', 'do': 'reply'},
      ],
    };
    await fill(t, [
      ('me', 'When should I leave for the station?', const [], null, const []),
      (
        'it',
        'Your trip has no train to Ernakulam yet, so I cannot say when to leave. Show me the ticket and I will work it out from the station, the traffic and how long the walk to your coach takes. Trains on this route leave from two different stations.',
        [ask],
        'normal',
        const ['precise location', 'trip plans'],
      ),
    ]);
    await shot(t, 'chat_ask', const Scaffold(body: AssistantScreen()), b: Brightness.dark);
  });
}
