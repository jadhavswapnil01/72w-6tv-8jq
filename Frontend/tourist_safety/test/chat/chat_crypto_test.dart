import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/chat/crypto/chat_crypto.dart';

Uint8List bytes(List<int> b) => Uint8List.fromList(b);

void main() {
  final groupKey = bytes(List.generate(16, (i) => i));
  final day = DateTime.utc(2026, 12, 3, 22, 30);

  test('a hint is the first 4 bytes of HMAC-SHA256(key, "hint" + yyyyMMdd), new every UTC day', () {
    expect(hex(ChatCrypto.hint(groupKey, day)), 'dc2c8b28'); // computed with Python hmac
    expect(hex(ChatCrypto.hint(groupKey, DateTime.utc(2026, 12, 4))), isNot('dc2c8b28'));
  });

  test('a group message opens with the group key and nothing else', () async {
    final hint = ChatCrypto.hint(groupKey, day);
    final sealed = await ChatCrypto.seal(groupKey, bytes(utf8.encode('meet at the gate')), hint);
    expect(utf8.decode((await ChatCrypto.open(groupKey, sealed, hint))!), 'meet at the gate');
    expect(await ChatCrypto.open(bytes(List.filled(16, 9)), sealed, hint), isNull, reason: 'wrong key');
    final tampered = Uint8List.fromList(sealed)..[sealed.length - 1] ^= 1;
    expect(await ChatCrypto.open(groupKey, tampered, hint), isNull, reason: 'changed on the way');
    expect(await ChatCrypto.open(groupKey, sealed, bytes([1, 2, 3, 4])), isNull, reason: 'hint is authenticated');
  });

  test('two people derive the same direct-message key from their X25519 keys', () async {
    final alice = await X25519().newKeyPair();
    final bob = await X25519().newKeyPair();
    final alicePub = bytes((await alice.extractPublicKey()).bytes);
    final bobPub = bytes((await bob.extractPublicKey()).bytes);
    final k1 = await ChatCrypto.directKey(alice, bobPub);
    final k2 = await ChatCrypto.directKey(bob, alicePub);
    expect(k1, k2);
    expect(k1, hasLength(32));
    final hint = ChatCrypto.hint(k1, day);
    final sealed = await ChatCrypto.seal(k1, bytes(utf8.encode('just us')), hint);
    expect(utf8.decode((await ChatCrypto.open(k2, sealed, hint))!), 'just us');
  });

  test('the direct conversation id matches the backend: dm- + sha256(sorted ids)[:24]', () {
    expect(ChatCrypto.directConversationId('me-1', 'friend-2'), 'dm-d3be640de02451fa757b5145');
    expect(ChatCrypto.directConversationId('friend-2', 'me-1'), 'dm-d3be640de02451fa757b5145');
  });

  test('a message with a voice note packs and unpacks, and too big a one is refused', () {
    final audio = bytes(List.generate(9000, (i) => i % 251));
    const body = MeshChatBody(
        id: 'm-1', conversationId: 'g-1', senderId: 'me-1', senderName: 'Asha', kind: 'voice',
        createdAt: 1764800000000, durationMs: 12000);
    final packed = body.pack(audio);
    final (back, gotAudio) = MeshChatBody.unpack(packed);
    expect(back.id, 'm-1');
    expect(back.senderName, 'Asha');
    expect(back.kind, 'voice');
    expect(back.durationMs, 12000);
    expect(gotAudio, audio);
    expect(() => body.pack(bytes(List.filled(ChatCrypto.maxMessage, 0))), throwsA(isA<MessageTooBig>()));
  });

  test('signature verifies and tampering fails', () async {
    final pair = await Ed25519().newKeyPair();
    final pub = base64.encode((await pair.extractPublicKey()).bytes);
    final msg = utf8.encode('m-1|g-1|abc|1764800000000');
    final sig = await ChatCrypto.sign(pair, msg);
    expect(await ChatCrypto.verify(pub, msg, sig), isTrue);
    final bad = Uint8List.fromList(msg)..[0] ^= 1;
    expect(await ChatCrypto.verify(pub, bad, sig), isFalse);
    expect(await ChatCrypto.verify('not-a-key', msg, sig), isFalse);
  });
}

String hex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
