import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:saarthi_core/saarthi_core.dart' show ChatEnvelope;
import 'package:tourist_safety/core/net/connectivity_service.dart';
import 'package:tourist_safety/features/chat/crypto/chat_crypto.dart';
import 'package:tourist_safety/features/chat/crypto/chat_keys.dart';
import 'package:tourist_safety/features/chat/data/chat_models.dart';
import 'package:tourist_safety/features/chat/transport/mesh_transport.dart';
import 'package:tourist_safety/features/chat/transport/routing_sender.dart';

/// Phones in range of each other: every queued envelope is fetched by every other phone.
class Air {
  final phones = <FakePort>[];
}

class _RefusingPort extends FakePort {
  _RefusingPort(super.air);

  @override
  Future<String> queueItem(Uint8List envelope, Uint8List hint,
      {required Duration ttl, required int hops, required Uint8List itemId, required Uint8List doneCommit,
      required int fragIndex, required int fragCount}) async {
    throw PlatformException(code: 'radio-unavailable');
  }
}

class FakePort implements ChatMailboxPort {
  FakePort(this.air) {
    air.phones.add(this);
  }
  final Air air;
  final served = <(Uint8List, Uint8List)>[];
  final inbox = <ChatEnvelope>[];

  @override
  Future<String> queue(
    Uint8List envelope,
    Uint8List hint, {
    required Duration ttl,
    required int hops,
  }) async {
    served.add((envelope, hint));
    for (final other in air.phones.where((p) => p != this)) {
      if (!other.inbox.any((e) => _same(e.envelope, envelope)) &&
          !other.served.any((s) => _same(s.$1, envelope))) {
        other.inbox.add(
          ChatEnvelope(envelope: envelope, hint: hint, receivedAtMs: 0, itemId: Uint8List(0), fragIndex: 0, fragCount: 1, doneCommit: Uint8List(0)),
        );
      }
    }
    return 'id';
  }

  @override
  Future<String> queueItem(
    Uint8List envelope,
    Uint8List hint, {
    required Duration ttl,
    required int hops,
    required Uint8List itemId,
    required Uint8List doneCommit,
    required int fragIndex,
    required int fragCount,
  }) async {
    served.add((envelope, hint));
    for (final other in air.phones.where((p) => p != this)) {
      other.inbox.add(
        ChatEnvelope(
          envelope: envelope,
          hint: hint,
          receivedAtMs: 0,
          itemId: itemId,
          fragIndex: fragIndex,
          fragCount: fragCount,
          doneCommit: doneCommit,
        ),
      );
    }
    return 'id';
  }

  final dones = <Uint8List>[];

  @override
  Future<void> publishDone(Uint8List itemId, Uint8List secret) async => dones.add(itemId);

  @override
  Future<void> cancel(List<String> ids) async {}

  @override
  Future<void> setListening(bool active) async {}

  /// The typing tag this phone has in its beacon (null when none).
  Uint8List? typingTag;

  @override
  Future<void> setTyping(Uint8List? tag) async => typingTag = tag;

  @override
  Future<void> setReceipt(Uint8List tag) async {}

  @override
  Future<List<ChatEnvelope>> drain() async {
    final out = [...inbox];
    inbox.clear();
    return out;
  }
}

bool _same(List<int> a, List<int> b) =>
    a.length == b.length &&
    List.generate(a.length, (i) => a[i] == b[i]).every((x) => x);

final groupKey = base64.encode(List.generate(16, (i) => i + 1));
final now = DateTime.utc(2026, 12, 3, 10);

Future<(ChatKeys, String)> person(
  String id,
  Map<String, SimpleKeyPair> pairs,
) async {
  final peers = {
    'groups': [
      {
        'group_id': 'g-1',
        'name': 'Goa trip',
        'group_key': groupKey,
        'members': [
          for (final e in pairs.entries)
            {
              'tourist_id': e.key,
              'name': e.key.toUpperCase(),
              'x25519_pub': base64.encode(
                (await e.value.extractPublicKey()).bytes,
              ),
            },
          {'tourist_id': 'no-key', 'name': 'Old app'},
        ],
      },
    ],
  };
  return (
    await ChatKeys.build(meId: id, identity: pairs[id]!, peers: peers),
    id,
  );
}

ChatMessage text(String id, String conv, String from, String body) =>
    ChatMessage(
      id: id,
      conversationId: conv,
      senderId: from,
      kind: ChatKind.text,
      body: body,
      origin: ChatOrigin.online,
      createdAt: now.millisecondsSinceEpoch,
      state: DeliveryState.sending,
    );

void main() {
  late Map<String, SimpleKeyPair> pairs;
  late Air air;

  setUp(() async {
    pairs = {
      for (final id in ['asha', 'ravi', 'meera'])
        id: await X25519().newKeyPair(),
    };
    air = Air();
  });

  MeshChatTransport phone(ChatKeys keys) => MeshChatTransport(
    keys: () => keys,
    port: FakePort(air),
    readFile: (_) async => null,
    saveAudio: (id, bytes) async => '/voice/$id',
    now: () => now,
  );

  test(
    'keys: the group, and a direct conversation with every member who has a key',
    () async {
      final (asha, _) = await person('asha', pairs);
      expect(
        asha.conversationIds,
        unorderedEquals([
          'g-1',
          ChatCrypto.directConversationId('asha', 'ravi'),
          ChatCrypto.directConversationId('asha', 'meera'),
        ]),
      );
      expect(asha.nameOf('ravi'), 'RAVI');
      expect(
        await asha.hints(now),
        hasLength(3),
        reason: 'yesterday, today and tomorrow for 3 conversations',
      );
    },
  );

  test('a group message reaches the others nearby', () async {
    final (ashaKeys, _) = await person('asha', pairs);
    final (raviKeys, _) = await person('ravi', pairs);
    final asha = phone(ashaKeys);
    final ravi = phone(raviKeys);

    expect(
      await asha.send(text('m-1', 'g-1', 'asha', 'Bus leaves at 6')),
      SendOutcome.queuedNearby,
    );
    final got = await ravi.receive();
    expect(got.messages.single.id, 'm-1');
    expect(got.messages.single.body, 'Bus leaves at 6');
    expect(got.messages.single.senderName, 'ASHA');
    expect(got.messages.single.origin, ChatOrigin.mesh);
    expect(got.messages.single.state, DeliveryState.received);
  });

  test('a direct message opens only for the two people in it', () async {
    final (ashaKeys, _) = await person('asha', pairs);
    final (raviKeys, _) = await person('ravi', pairs);
    final (meeraKeys, _) = await person('meera', pairs);
    final asha = phone(ashaKeys);
    final ravi = phone(raviKeys);
    final meera = phone(meeraKeys);
    final dm = ChatCrypto.directConversationId('asha', 'ravi');

    await asha.send(text('m-2', dm, 'asha', 'just us'));
    expect((await ravi.receive()).messages.single.body, 'just us');
    expect((await meera.receive()).messages, isEmpty);
    expect(
      (ravi.port as FakePort).served,
      isEmpty,
      reason: 'direct messages are not passed on in Dart',
    );
  });

  test(
    'no keys for a conversation, or a voice note too big for Bluetooth: it waits for the internet',
    () async {
      final (ashaKeys, _) = await person('asha', pairs);
      final asha = MeshChatTransport(
        keys: () => ashaKeys,
        port: FakePort(air),
        readFile: (_) async => Uint8List(ChatCrypto.maxMessage),
        saveAudio: (id, bytes) async => '/voice/$id',
        now: () => now,
      );
      expect(
        await asha.send(text('m-3', 'g-unknown', 'asha', 'hi')),
        SendOutcome.waitForNetwork,
      );
      final voice = ChatMessage(
        id: 'm-4',
        conversationId: 'g-1',
        senderId: 'asha',
        kind: ChatKind.voice,
        mediaPath: '/v.ogg',
        durationMs: 30000,
        origin: ChatOrigin.online,
        createdAt: 1,
        state: DeliveryState.sending,
      );
      expect(await asha.send(voice), SendOutcome.waitForNetwork);
      expect((asha.port as FakePort).served, isEmpty);
    },
  );

  group('routing', () {
    NetState online() => const NetState(
      online: true,
      internet: Reach.yes,
      backend: Reach.yes,
      transport: Transport.wifi,
    );
    NetState offline() => const NetState(
      online: false,
      internet: Reach.no,
      backend: Reach.no,
      transport: Transport.none,
    );

    test(
      'online goes to the backend; offline goes to phones nearby once, then waits for the internet',
      () async {
        final calls = <String>[];
        var net = offline();
        final router = RoutingSender(
          net: () => net,
          online: (m) async {
            calls.add('online ${m.id}');
            return SendOutcome.sent;
          },
          nearby: (m) async {
            calls.add('nearby ${m.id}');
            return SendOutcome.queuedNearby;
          },
        );
        final m = text('m-5', 'g-1', 'asha', 'hi');
        expect(await router.send(m), SendOutcome.queuedNearby);
        expect(
          await router.send(m.copyWith(state: DeliveryState.nearby)),
          SendOutcome.waitForNetwork,
        );
        net = online();
        expect(
          await router.send(m.copyWith(state: DeliveryState.nearby)),
          SendOutcome.sent,
        );
        expect(calls, ['nearby m-5', 'online m-5']);
      },
    );
  });

  test('no key gives the noKey reason', () async {
    final t = MeshChatTransport(
      keys: () => ChatKeys.empty,
      port: FakePort(air),
      readFile: (_) async => null,
      saveAudio: (id, bytes) async => '/voice/$id',
      now: () => now,
    );
    expect(await t.send(text('nk-1', 'g-1', 'asha', 'hi')), SendOutcome.waitForNetwork);
    expect(t.waitReasonOf('nk-1'), WaitReason.noKey);
  });

  test('platform error radio-unavailable gives needsAppOrProtection, or bluetoothOff when Bluetooth is off', () async {
    final (ashaKeys, _) = await person('asha', pairs);
    for (final (btOn, reason) in [(true, WaitReason.needsAppOrProtection), (false, WaitReason.bluetoothOff)]) {
      final told = <String, WaitReason?>{};
      final t = MeshChatTransport(
        keys: () => ashaKeys,
        port: _RefusingPort(air),
        readFile: (_) async => null,
        saveAudio: (id, bytes) async => '/voice/$id',
        now: () => now,
        bluetoothOn: () async => btOn,
        onWait: (id, why) => told[id] = why,
      );
      expect(await t.send(text('ru-1', 'g-1', 'asha', 'hi')), SendOutcome.waitForNetwork);
      expect(t.waitReasonOf('ru-1'), reason);
      expect(told['ru-1'], reason);
    }
  });

  test('message over 96 KiB waits with reason tooBig', () async {
    final (ashaKeys, _) = await person('asha', pairs);
    final asha = phone(ashaKeys);
    final rnd = Random(1);
    final huge = base64.encode([for (var i = 0; i < 90000; i++) rnd.nextInt(256)]);
    expect(await asha.send(text('big-1', 'g-1', 'asha', huge)), SendOutcome.waitForNetwork);
    expect(asha.waitReasonOf('big-1'), WaitReason.tooBig);
  });

  test('a large message travels in pieces and opens whole', () async {
    final (ashaKeys, _) = await person('asha', pairs);
    final (raviKeys, _) = await person('ravi', pairs);
    final ashaPort = FakePort(air);
    final asha = MeshChatTransport(
      keys: () => ashaKeys,
      port: ashaPort,
      readFile: (_) async => null,
      saveAudio: (id, bytes) async => '/voice/$id',
      now: () => now,
    );
    final ravi = phone(raviKeys);
    final rnd = Random(2);
    final long = base64.encode([for (var i = 0; i < 20000; i++) rnd.nextInt(256)]);
    expect(await asha.send(text('long-1', 'g-1', 'asha', long)), SendOutcome.queuedNearby);
    expect(ashaPort.served.length, greaterThan(1), reason: 'more than one 8 KiB piece');
    final got = await ravi.receive();
    expect(got.messages.single.body, long);
  });

  test('a direct message reaching its person tells the carriers to stop', () async {
    final (ashaKeys, _) = await person('asha', pairs);
    final (raviKeys, _) = await person('ravi', pairs);
    final raviPort = FakePort(air);
    final asha = phone(ashaKeys);
    final ravi = MeshChatTransport(
      keys: () => raviKeys,
      port: raviPort,
      readFile: (_) async => null,
      saveAudio: (id, bytes) async => '/voice/$id',
      now: () => now,
    );
    final dm = ChatCrypto.directConversationId('asha', 'ravi');
    await asha.send(text('dm-1', dm, 'asha', 'hello'));
    await ravi.receive();
    await Future<void>.delayed(Duration.zero);
    expect(raviPort.dones, hasLength(1));
    expect(raviPort.dones.single, ChatCrypto.itemId('dm-1'));
  });
}
