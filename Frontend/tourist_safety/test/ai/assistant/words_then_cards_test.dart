import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tourist_safety/app/shell/shell_tabs.dart';
import 'package:tourist_safety/app/theme/app_theme.dart';
import 'package:tourist_safety/core/net/connectivity_service.dart';
import 'package:tourist_safety/features/ai/assistant/assistant_screen.dart';
import 'package:tourist_safety/features/ai/assistant/chat_cards.dart';
import 'package:tourist_safety/features/ai/assistant/online_assistant.dart';
import 'package:tourist_safety/features/ai/assistant/streaming_markdown.dart';
import 'package:tourist_safety/main_screen.dart';
import 'package:tourist_safety/models/user_model.dart';
import 'package:tourist_safety/providers/sse_providers.dart';
import 'package:tourist_safety/services/api_service.dart';
import 'package:tourist_safety/services/database_service.dart';

class _Api extends Fake implements ApiService {
  @override
  String get baseUrl => 'http://saarthi.test/api';

  @override
  Future<Map<String, String>> getHeaders({bool includeAuth = false}) async => {};
}

class _Db extends Fake implements DatabaseService {
  @override
  Future<UserModel?> getUserProfile() async => null;
}

/// Seen on a phone with 3.3.3: three or four words, nothing for some seconds, then a card and all the rest at once.
void main() {
  late StreamController<List<int>> server;
  void send(String event, Object data) =>
      server.add(utf8.encode('${event == 'delta' ? '' : 'event: $event\n'}data: ${jsonEncode({event: data})}\n\n'));
  Future<void> end(WidgetTester t) async {
    server.add(utf8.encode('data: [DONE]\n\n'));
    unawaited(server.close());
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  }

  String words(WidgetTester t) => t.widgetList<StreamingMarkdown>(find.byType(StreamingMarkdown)).lastOrNull?.text ?? '';

  Future<void> open(WidgetTester t) async {
    SharedPreferences.setMockInitialValues({});
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    await databaseFactory.setDatabasesPath(Directory.systemTemp.createTempSync('saarthi').path);
    t.view
      ..physicalSize = const Size(1080, 2400)
      ..devicePixelRatio = 2.75;
    addTearDown(t.view.reset);
    MainShell.currentTab.value = ShellTabs.chat; // in front: no notification that the answer is there
    addTearDown(() => MainShell.currentTab.value = ShellTabs.home);
    final online = OnlineAssistant(
      api: _Api(),
      db: _Db(),
      clientFactory: () => MockClient.streaming((request, body) async => http.StreamedResponse(server.stream, 200)),
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [netStateProvider.overrideWith((ref) => Stream.value(NetState.initial))],
        child: MaterialApp(theme: buildTheme(Brightness.dark), home: Scaffold(body: AssistantScreen(online: online))),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> ask(WidgetTester t, String question) async {
    server = StreamController();
    await t.enterText(find.byType(TextField), question);
    await t.testTextInput.receiveAction(TextInputAction.send);
    // The chat is kept in a file: that takes real time.
    for (var i = 0; i < 100 && !server.hasListener; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 10));
    }
    expect(server.hasListener, isTrue);
  }

  testWidgets('all the words come first, without a stop, then the cards; only the buttons for an emergency do not wait', (t) async {
    await open(t);
    await ask(t, 'tell me a good lunch');
    const sentences = [
      'Sure, here you go! The closest one is **Lotus Corner**, 350 m away, about five minutes on foot. ',
      'Blue Lantern is a little further, and cheaper. ',
      'Tulsi Thali closes first, so go there early if you want sweets.',
    ];
    final whole = sentences.join();
    var stood = 0, longest = 0, at = 0;
    Future<void> watch(int ms) async {
      for (var i = 0; i < ms; i += 50) {
        final before = words(t);
        await t.pump(const Duration(milliseconds: 50));
        at += 50;
        final now = words(t);
        expect(whole.startsWith(now), isTrue, reason: 'what stands there stays');
        if (now != whole) expect(find.byType(ChatCards), findsNothing, reason: 'a card after $at ms, before the last word');
        if (now.isEmpty || now == whole) continue;
        stood = now == before ? stood + 50 : 0;
        longest = math.max(longest, stood);
      }
    }

    for (final s in sentences) {
      send('delta', s);
      if (s != sentences.last) await watch(900);
    }
    send('block', {
      'type': 'place_list',
      'id': 'l1',
      'title': 'Food',
      'kind': 'food',
      'items': [
        {'name': 'Lotus Corner', 'lat': 26.9, 'lng': 75.8, 'distance_m': 350, 'walk_min': 5},
        {'name': 'Blue Lantern', 'lat': 26.9, 'lng': 75.81, 'distance_m': 520, 'walk_min': 7},
      ],
    });
    send('done', {'depth': 'short'});
    await end(t);
    await watch(2500);
    expect(words(t), whole);
    expect(longest, lessThan(300), reason: 'the words stood still for $longest ms');
    expect(find.byType(ChatCards), findsOneWidget);
    expect(find.byTooltip('Stop'), findsNothing);
    await t.pumpAndSettle();
    expect(t.getTopLeft(find.byType(ChatCards)).dy, greaterThan(t.getBottomLeft(find.byType(StreamingMarkdown)).dy));

    await ask(t, 'tell me a story');
    await t.pump(const Duration(milliseconds: 300));
    send('action', {'id': 'a1', 'kind': 'show_sos', 'label': 'Open SOS'});
    await t.pump(const Duration(milliseconds: 50));
    await t.pump(const Duration(milliseconds: 50));
    send('delta', 'Go to where people are, and call 112. Keep the phone in your hand. ');
    await t.pump(const Duration(milliseconds: 50));
    expect(find.textContaining('call 112'), findsNothing);
    final sos = t.getTopLeft(find.text('Open SOS')).dy;
    await t.pump(const Duration(milliseconds: 1500));
    expect(t.getTopLeft(find.textContaining('call 112')).dy, greaterThan(sos), reason: 'they stand above the words');
    expect(t.getTopLeft(find.text('Open SOS')).dy, sos, reason: 'and do not move under a finger');
    await end(t);
    await t.pumpAndSettle();
  });
}
