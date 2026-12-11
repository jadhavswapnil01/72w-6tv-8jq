import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tourist_safety/features/chat/crypto/chat_crypto.dart';
import 'package:tourist_safety/features/chat/data/chat_db.dart';
import 'package:tourist_safety/features/chat/data/chat_models.dart';
import 'package:tourist_safety/features/chat/data/chat_repository.dart';

import 'chat_fakes.dart';

void main() {
  sqfliteFfiInit();
  late ChatDb db;
  late FakeBackend backend;
  late int clock;

  Future<ChatRepository> repo(ChatSender sender) async {
    final r = ChatRepository(
      db: db,
      backend: backend,
      sender: sender,
      meId: me,
      now: () => clock,
    );
    addTearDown(r.dispose);
    await r.syncConversations();
    return r;
  }

  setUp(() async {
    db = await ChatDb.open(databaseFactoryFfi, inMemoryDatabasePath);
    backend = FakeBackend()
      ..serverConversations = [
        ChatConversation(
          id: groupCid,
          kind: ConversationKind.group,
          title: 'Goa trip',
          groupId: groupCid,
          unread: 2,
          updatedAt: 500,
        ),
        ChatConversation(
          id: 'dm-old',
          kind: ConversationKind.direct,
          title: 'Ravi',
          peerId: 'r',
          updatedAt: 100,
        ),
      ];
    clock = 1000;
  });
  tearDown(() => db.close());

  test(
    'conversations come from the server, newest activity first, with their unread counts',
    () async {
      final r = await repo(ScriptedSender([SendOutcome.sent]));
      final list = await r.watchConversations().first;
      expect(list.map((c) => c.id), [groupCid, 'dm-old']);
      expect(list.first.title, 'Goa trip');
      expect(list.first.unread, 2);
    },
  );

  test('a sent message shows at once as sending, then as sent', () async {
    final r = await repo(ScriptedSender([SendOutcome.sent]));
    final states = <List<DeliveryState>>[];
    final sub = r
        .watchMessages(groupCid)
        .listen((ms) => states.add([for (final m in ms) m.state]));
    addTearDown(sub.cancel);
    await eventually(
      () => states.isNotEmpty,
    ); // the empty conversation is on screen first

    final m = await r.send(ChatDraft.text(groupCid, '  Meet at 6  '));
    expect(m.body, 'Meet at 6');
    expect(m.senderId, me);
    await r.flush();
    await eventually(() => listEquals(states.last, [DeliveryState.sent]));
    expect(states.first, isEmpty);
    expect(states, anyElement(equals([DeliveryState.sending])));
    expect(states.last, [DeliveryState.sent]);
    final conv = (await r.watchConversations().first).first;
    expect(conv.lastMessage?.id, m.id);
    expect(conv.updatedAt, m.createdAt);
  });

  test(
    'a message that cannot go out now waits and goes out once, with the same id, later',
    () async {
      final sender = ScriptedSender([SendOutcome.retryLater, SendOutcome.sent]);
      final r = await repo(sender);
      final m = await r.send(ChatDraft.text(groupCid, 'hello'));
      await r.flush();
      expect(
        (await r.watchMessages(groupCid).first).single.state,
        DeliveryState.sending,
      );

      await r.flush();
      expect(sender.sent, [m.id], reason: 'not due yet: waits for its backoff');
      clock += 60 * 1000;
      await r.flush();
      await r.flush();
      expect(sender.sent, [m.id, m.id]);
      expect(
        (await r.watchMessages(groupCid).first).single.state,
        DeliveryState.sent,
      );
    },
  );

  test(
    'a refused message is marked failed instead of retried forever',
    () async {
      final sender = ScriptedSender([SendOutcome.refused]);
      final r = await repo(sender);
      await r.send(ChatDraft.text(groupCid, 'hello'));
      await r.flush();
      clock += 10 * 60 * 1000;
      await r.flush();
      expect(sender.sent, hasLength(1));
      expect(
        (await r.watchMessages(groupCid).first).single.state,
        DeliveryState.failed,
      );
    },
  );

  test(
    'a received message counts as unread unless its conversation is on screen',
    () async {
      final r = await repo(ScriptedSender([SendOutcome.sent]));
      await r.receive(incoming('a', 600));
      expect((await r.watchConversations().first).first.unread, 3);

      r.opened(groupCid);
      await r.receive(incoming('b', 700));
      expect(
        (await r.watchConversations().first).first.unread,
        0,
        reason: 'opening reads it',
      );
      expect(backend.reads.last, '$groupCid<=700');
    },
  );

  test(
    'the same message from the live stream and a page fetch is stored once',
    () async {
      final r = await repo(ScriptedSender([SendOutcome.sent]));
      await r.receive(incoming('a', 600));
      backend.page.add(incoming('a', 600));
      await r.loadLatest(groupCid);
      expect(await r.watchMessages(groupCid).first, hasLength(1));
      expect(
        (await r.watchConversations().first).first.unread,
        3,
        reason: 'not counted twice',
      );
    },
  );

  test(
    'the server echo of my own message keeps the local voice file',
    () async {
      final r = await repo(ScriptedSender([SendOutcome.sent]));
      final m = await r.send(
        ChatDraft.voice(groupCid, '/files/v1.m4a', durationMs: 4000),
      );
      await r.flush();
      await r.receive(
        m.copyWith(
          mediaPath: null,
          mediaId: 'media-9',
          state: DeliveryState.received,
        ),
      );
      final stored = (await r.watchMessages(groupCid).first).single;
      expect(stored.mediaPath, '/files/v1.m4a');
      expect(stored.mediaId, 'media-9');
      expect(stored.state, DeliveryState.sent);
    },
  );

  test(
    'handed to phones nearby, a message shows so and still goes to the backend later',
    () async {
      final sender = ScriptedSender([
        SendOutcome.queuedNearby,
        SendOutcome.sent,
      ]);
      final r = await repo(sender);
      final m = await r.send(ChatDraft.text(groupCid, 'no signal here'));
      await r.flush();
      final stored = (await r.watchMessages(groupCid).first).single;
      expect(stored.state, DeliveryState.nearby);
      expect(stored.origin, ChatOrigin.mesh);
      await r.retryNow(); // the internet is back
      expect(sender.sent, [m.id, m.id]);
      expect(
        (await r.watchMessages(groupCid).first).single.state,
        DeliveryState.sent,
      );
    },
  );

  test(
    'a voice note fetched from the server is remembered on the phone',
    () async {
      final r = await repo(ScriptedSender([SendOutcome.sent]));
      await r.receive(incoming('v-1', 700).copyWith(mediaId: 'media-1'));
      await r.rememberMedia('v-1', '/voice/v-1.m4a');
      final stored = (await r.watchMessages(groupCid).first).firstWhere(
        (m) => m.id == 'v-1',
      );
      expect(stored.mediaPath, '/voice/v-1.m4a');
      expect(stored.mediaId, 'media-1');
    },
  );

  test(
    'with no internet, a direct conversation starts on the phone under the id the server will use',
    () async {
      final r = await repo(ScriptedSender([SendOutcome.sent]));
      backend.reachable = false;
      final c = await r.startDirect(friend, title: 'Asha');
      expect(c.id, ChatCrypto.directConversationId(me, friend));
      expect(
        (c.kind, c.peerId, c.title),
        (ConversationKind.direct, friend, 'Asha'),
      );
      expect(
        (await r.watchConversations().first).map((x) => x.id),
        contains(c.id),
      );
    },
  );

  test(
    'a direct conversation started offline is created on the server at the next sync',
    () async {
      final r = await repo(ScriptedSender([SendOutcome.sent]));
      backend.reachable = false;
      await r.startDirect(friend, title: 'Asha');
      backend.reachable = true;
      await r.syncConversations();
      expect(backend.directs, [friend]);
      await r.syncConversations();
      expect(backend.directs, [
        friend,
        friend,
      ], reason: 'still unknown to this fake server: tried again, harmlessly');
    },
  );

  test(
    'each new message from someone else is announced once, for notifications',
    () async {
      final r = await repo(ScriptedSender([SendOutcome.sent]));
      final heard = <String>[];
      r.incoming.listen((m) => heard.add(m.id));
      await r.receive(incoming('n-1', 700));
      await r.receive(
        incoming('n-1', 700),
      ); // the same one again (stream and phones nearby)
      await r.send(ChatDraft.text(groupCid, 'mine'));
      await r.flush();
      await settle();
      expect(heard, ['n-1']);
    },
  );

  test('messages list oldest first', () async {
    final r = await repo(ScriptedSender([SendOutcome.sent]));
    await r.receive(incoming('late', 900));
    await r.receive(incoming('early', 600));
    expect((await r.watchMessages(groupCid).first).map((m) => m.id), [
      'early',
      'late',
    ]);
  });

  test('gateway uploads each mesh-received message once when back online', () async {
    final posted = <String>[];
    final r = ChatRepository(
      db: db,
      backend: backend,
      sender: ScriptedSender([SendOutcome.sent]),
      meId: me,
      now: () => clock,
      relayUpload: (m, sig) async {
        posted.add('${m.id}:$sig');
        return {'ravi'};
      },
    );
    addTearDown(r.dispose);
    await r.syncConversations();
    final m = ChatMessage(
      id: 'relay-msg-1',
      conversationId: groupCid,
      senderId: 'ravi',
      kind: ChatKind.text,
      body: 'at the gate',
      origin: ChatOrigin.mesh,
      createdAt: 900,
      state: DeliveryState.received,
      signature: 'c2ln',
    );
    await r.receive(m);
    await r.rememberRelay(m);
    expect(await r.uploadRelays(), 1);
    expect(await r.uploadRelays(), 0, reason: 'posted once');
    expect(posted, ['relay-msg-1:c2ln']);
  });
}
