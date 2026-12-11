import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tourist_safety/core/net/connectivity_service.dart';
import 'package:tourist_safety/features/ai/assistant/assistant_language.dart';
import 'package:tourist_safety/features/ai/assistant/assistant_router.dart';
import 'package:tourist_safety/features/chat/chat_session.dart';
import 'package:tourist_safety/features/chat/crypto/chat_keys.dart';
import 'package:tourist_safety/features/chat/data/chat_db.dart';
import 'package:tourist_safety/features/chat/data/chat_models.dart';
import 'package:tourist_safety/features/chat/data/chat_repository.dart';
import 'package:tourist_safety/features/chat/saarthi/local_responder.dart';
import 'package:tourist_safety/features/chat/transport/chat_transport_selector.dart';
import 'package:tourist_safety/features/chat/transport/mesh_transport.dart'
    show MeshInbound;

import 'chat_fakes.dart';

class ModelOnPhone implements LocalBackend {
  final asked = <String>[];

  @override
  Future<bool> available() async => true;

  @override
  Stream<String> answer(
    String question, {
    List<HistoryTurn> history = const [],
    bool personal = true,
    AssistantLanguage? replyLanguage,
  }) async* {
    asked.add(question);
    yield 'Bus 12.';
  }
}

void main() {
  sqfliteFfiInit();
  late ChatRepository repo;
  late ScriptedSender sender;
  late StreamController<Map<String, dynamic>> live;
  late StreamController<void> resync;
  late StreamController<NetState> net;
  late StreamController<void> nearbyArrived;
  late List<ChatMessage> nearby;
  late List<List<Uint8List>> hintsSet;
  late ChatSession session;
  late ModelOnPhone model;
  late ChatRoute route;

  setUp(() async {
    sender = ScriptedSender([SendOutcome.retryLater]);
    final db = await ChatDb.open(databaseFactoryFfi, inMemoryDatabasePath);
    addTearDown(db.close);
    final backend = FakeBackend()
      ..serverConversations = [
        ChatConversation(
          id: groupCid,
          kind: ConversationKind.group,
          title: 'Goa trip',
          groupId: groupCid,
          updatedAt: 1,
        ),
      ];
    repo = ChatRepository(
      db: db,
      backend: backend,
      sender: sender,
      meId: me,
      now: () => 1000,
    );
    live = StreamController.broadcast();
    resync = StreamController.broadcast();
    net = StreamController.broadcast();
    nearbyArrived = StreamController.broadcast();
    nearby = [];
    hintsSet = [];
    model = ModelOnPhone();
    route = ChatRoute.mesh;
    session = ChatSession(
      repo: repo,
      live: live.stream,
      resync: resync.stream,
      net: net.stream,
      nearbyArrived: nearbyArrived.stream,
      receiveNearby: () async {
        final out = [...nearby];
        nearby.clear();
        return MeshInbound(out, const []);
      },
      sendAck: (_, _) async {},
      setListening: (_) async {},
      setHints: (h) async => hintsSet.add(h),
      responder: LocalChatResponder(local: model, meId: me),
      routeNow: () => route,
      now: () => DateTime.utc(2026, 12, 3, 10),
    );
    addTearDown(session.dispose);
    await session.start();
  });

  test('a message on the live stream is stored in its conversation', () async {
    live.add({
      'event': 'chat_message',
      'data': {
        'id': 'm-1',
        'conversation_id': groupCid,
        'sender_id': friend,
        'sender_name': 'Asha',
        'kind': 'text',
        'body': 'Bus at 6',
        'origin': 'online',
        'created_at': 900,
      },
    });
    await settle();
    final messages = await repo.watchMessages(groupCid).first;
    expect(messages.single.body, 'Bus at 6');
    expect(messages.single.state, DeliveryState.received);
  });

  test(
    'Saarthi answering shows per conversation until it is done or fails',
    () async {
      final seen = <Set<String>>[];
      session.aiAnswering.listen(seen.add);
      live.add({
        'event': 'chat_ai_status',
        'data': {'conversation_id': groupCid, 'status': 'pending'},
      });
      live.add({
        'event': 'chat_ai_status',
        'data': {'conversation_id': groupCid, 'status': 'done'},
      });
      await eventually(() => seen.length >= 2);
      expect(seen, [
        {groupCid},
        <String>{},
      ]);
    },
  );

  test(
    "Saarthi's answer arriving ends 'writing', even when its done event was lost",
    () async {
      final seen = <Set<String>>[];
      session.aiAnswering.listen(seen.add);
      live.add({
        'event': 'chat_ai_status',
        'data': {'conversation_id': groupCid, 'status': 'pending'},
      });
      live.add({
        'event': 'chat_message',
        'data': {
          'id': 'ai-1',
          'conversation_id': groupCid,
          'sender_id': 'saarthi',
          'sender_name': 'Saarthi',
          'kind': 'ai',
          'body': 'Call 112.',
          'origin': 'online',
          'created_at': 950,
        },
      });
      await eventually(() => seen.length >= 2);
      expect(seen.last, isEmpty);
      expect(session.answeringNow, isEmpty);
    },
  );

  test("'writing' with no answer and no news ends by itself", () async {
    final quick = ChatSession(
      repo: repo,
      live: live.stream,
      resync: resync.stream,
      net: net.stream,
      nearbyArrived: nearbyArrived.stream,
      receiveNearby: () async => const MeshInbound([], []),
      sendAck: (_, _) async {},
      setListening: (_) async {},
      setHints: (_) async {},
      routeNow: () => ChatRoute.internet,
      answeringTimeout: const Duration(milliseconds: 50),
    );
    addTearDown(quick.dispose);
    await quick.start();
    final seen = <Set<String>>[];
    quick.aiAnswering.listen(seen.add);
    live.add({
      'event': 'chat_ai_status',
      'data': {'conversation_id': groupCid, 'status': 'pending'},
    });
    await eventually(() => seen.length >= 2);
    expect(seen, [
      {groupCid},
      <String>{},
    ]);
  });

  test(
    "Saarthi's note that it could not answer shows in the conversation but is not unread",
    () async {
      live.add({
        'event': 'chat_message',
        'data': {
          'id': 'n-1',
          'conversation_id': groupCid,
          'sender_id': 'saarthi',
          'sender_name': 'Saarthi',
          'kind': 'system',
          'body': 'Saarthi could not answer just now. Ask again in a minute.',
          'reply_to': 't-1',
          'origin': 'online',
          'created_at': 950,
        },
      });
      await settle();
      final notes = (await repo.watchMessages(groupCid).first).where(
        (m) => m.kind == ChatKind.system,
      );
      expect(notes.map((m) => m.replyTo), ['t-1']);
      expect(
        (await repo.watchConversations().first).single.unread,
        0,
        reason: 'a note, not a message to read',
      );
    },
  );

  Future<ChatKeys> groupKeys() async => ChatKeys.build(
    meId: me,
    identity: await testPair(),
    peers: {
      'groups': [
        {
          'group_id': groupCid,
          'group_key': 'AQIDBAUGBwgJCgsMDQ4PEA==',
          'members': [],
        },
      ],
    },
  );

  test(
    "a group's members other than me can be mentioned; in a direct chat, the other person",
    () async {
      await session.useKeys(
        await ChatKeys.build(
          meId: me,
          identity: await testPair(),
          peers: {
            'groups': [
              {
                'group_id': groupCid,
                'group_key': 'AQIDBAUGBwgJCgsMDQ4PEA==',
                'members': [
                  {'tourist_id': me, 'name': 'Me'},
                  {'tourist_id': 'r-1', 'name': 'Ravi'},
                  {'tourist_id': 'a-1', 'name': 'Asha'},
                ],
              },
            ],
          },
        ),
      );
      expect(
        [for (final p in await session.members(groupCid)) (p.id, p.name)],
        [('r-1', 'Ravi'), ('a-1', 'Asha')],
      );
      final dm = await session.directWith('a-1', name: 'Asha');
      expect(
        [for (final p in await session.members(dm.id)) (p.id, p.name)],
        [('a-1', 'Asha')],
      );
      expect(await session.members('nobody'), isEmpty);
    },
  );

  test('messages fetched from phones nearby are stored', () async {
    await session.useKeys(await groupKeys());
    nearby.add(incoming('m-2', 950, body: 'over Bluetooth'));
    nearbyArrived.add(null);
    await settle();
    expect(
      (await repo.watchMessages(groupCid).first).single.body,
      'over Bluetooth',
    );
  });

  test(
    'without keys (offline at start), messages from phones nearby wait instead of being dropped',
    () async {
      nearby.add(incoming('m-3', 960, body: 'kept'));
      nearbyArrived.add(null);
      await settle();
      expect(nearby, hasLength(1), reason: 'not taken from the native inbox');
      await session.useKeys(await groupKeys());
      await settle();
      expect((await repo.watchMessages(groupCid).first).single.body, 'kept');
    },
  );

  test('a usable internet link sends what waits in the outbox', () async {
    await repo.send(ChatDraft.text(groupCid, 'hello'));
    await repo.flush();
    expect(sender.sent, hasLength(1));
    net.add(
      const NetState(
        online: true,
        internet: Reach.yes,
        backend: Reach.yes,
        transport: Transport.wifi,
      ),
    );
    await eventually(() => sender.sent.length >= 2);
    expect(
      sender.sent,
      hasLength(2),
      reason: 'retried at once instead of after the backoff',
    );
    net.add(
      const NetState(
        online: false,
        internet: Reach.no,
        backend: Reach.no,
        transport: Transport.none,
      ),
    );
    await settle();
    expect(sender.sent, hasLength(2), reason: 'going offline does not retry');
  });

  test('new keys tell the radio which conversations to fetch', () async {
    await session.useKeys(await groupKeys());
    expect(
      hintsSet.last,
      hasLength(2),
      reason: 'today and tomorrow for the one groupCid',
    );
  });

  test(
    'offline, @saarthi is answered by this phone and the answer goes out like a message',
    () async {
      final answering = <Set<String>>[];
      session.aiAnswering.listen(answering.add);
      final q = await session.send(
        ChatDraft.text(groupCid, '@\u2060saarthi which bus to the fort?'),
      );
      await eventually(() => answering.length >= 2);
      final list = await repo.watchMessages(groupCid).first;
      final answer = list.firstWhere((m) => m.kind == ChatKind.ai);
      expect(answer.body, 'Bus 12.');
      expect(answer.replyTo, q.id);
      expect(answer.origin, ChatOrigin.localAi);
      await eventually(() => sender.sent.contains(answer.id));
      expect(
        sender.sent,
        contains(answer.id),
        reason: 'sent to others like any message',
      );
      expect(answering, [
        {groupCid},
        <String>{},
      ], reason: 'shown as writing meanwhile');
    },
  );

  test('online, the server answers @saarthi; the phone does not', () async {
    route = ChatRoute.internet;
    await session.send(ChatDraft.text(groupCid, '@\u2060saarthi which bus?'));
    await settle();
    expect(model.asked, isEmpty);
    expect(
      (await repo.watchMessages(groupCid).first).where(
        (m) => m.kind != ChatKind.text,
      ),
      isEmpty,
    );
  });
}
