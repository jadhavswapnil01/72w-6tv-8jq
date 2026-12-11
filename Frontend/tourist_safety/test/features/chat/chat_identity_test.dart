import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/chat/crypto/chat_identity.dart';

class MemoryVault implements KeyVault {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

void main() {
  late MemoryVault vault;
  late List<String> uploaded;
  late List<String> signers;

  ChatIdentity identity() => ChatIdentity(
    vault: vault,
    upload: (pub, signer) async {
      uploaded.add(pub);
      signers.add(signer);
    },
  );

  setUp(() {
    vault = MemoryVault();
    uploaded = [];
    signers = [];
  });

  test(
    'the first time, a key pair is made, kept and its public half published',
    () async {
      final pair = await identity().ensure('asha', serverPub: null);
      final pub = base64.encode((await pair.extractPublicKey()).bytes);
      expect(uploaded, [pub]);
      expect(vault.values.keys, ['chat_x25519_asha', 'chat_ed25519_asha']);
    },
  );

  test(
    'afterwards the same key is used and nothing is uploaded again',
    () async {
      final first = await identity().ensure('asha', serverPub: null);
      final pub = base64.encode((await first.extractPublicKey()).bytes);
      final again = await identity().ensure('asha', serverPub: pub, serverSigner: signers.single);
      expect(
        await again.extractPrivateKeyBytes(),
        await first.extractPrivateKeyBytes(),
      );
      expect(uploaded, hasLength(1));
    },
  );

  test(
    'the server holding a different key (another phone) gets this one',
    () async {
      await identity().ensure(
        'asha',
        serverPub: base64.encode(List.filled(32, 9)),
      );
      expect(uploaded, hasLength(1));
    },
  );

  test(
    'each user on the phone has their own key, and sign-out forgets it',
    () async {
      final asha = await identity().ensure('asha', serverPub: null);
      final ravi = await identity().ensure('ravi', serverPub: null);
      expect(
        await asha.extractPrivateKeyBytes(),
        isNot(await ravi.extractPrivateKeyBytes()),
      );
      await identity().forget('asha');
      expect(vault.values.keys.where((k) => k.startsWith('chat_x25519_')), ['chat_x25519_ravi']);
    },
  );

  test('an upload that fails is tried again next time', () async {
    var fail = true;
    final id = ChatIdentity(
      vault: vault,
      upload: (pub, _) async {
        if (fail) throw Exception('offline');
        uploaded.add(pub);
      },
    );
    final pair = await id.ensure('asha', serverPub: null);
    expect(
      pair,
      isA<SimpleKeyPair>(),
      reason: 'the key works offline even before it is published',
    );
    fail = false;
    await id.ensure('asha', serverPub: null);
    expect(uploaded, hasLength(1));
  });
}
