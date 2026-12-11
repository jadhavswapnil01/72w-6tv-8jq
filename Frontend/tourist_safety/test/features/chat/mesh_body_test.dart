import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/chat/crypto/chat_crypto.dart';
import 'package:tourist_safety/features/chat/crypto/mesh_body.dart';

Map<String, Object?> fields(MeshChatBody b) => {
  'id': b.id,
  'conversation': b.conversationId,
  'sender': b.senderId,
  'name': b.senderName,
  'kind': b.kind,
  'body': b.body,
  'at': b.createdAt,
  'reply': b.replyTo,
  'ms': b.durationMs,
  'wave': b.waveform,
  'auth': b.auth,
  'origin': b.origin,
};

void main() {
  const message = MeshChatBody(
    id: '0193f2a1-7b4c-7def-8a12-3456789abcde',
    conversationId: 'grp-0a1b2c3d4e5f',
    senderId: 'DTID-0123456789ABCDEF',
    senderName: 'Abhinav',
    kind: 'text',
    body:
        'We are near the main gate, where are you? Come to the parking, '
        'the bus is waiting for everyone',
    createdAt: 1765270000123,
    replyTo: '0193f2a1-0000-7def-8a12-3456789abcde',
    auth: {
      'DTID-FEDCBA9876543210': '0011223344556677',
      'DTID-00112233445566AA': '8899aabbccddeeff',
    },
    origin: 'mesh',
  );

  test(
    'a group message packs small, reads back the same, and fits one Bluetooth packet',
    () {
      final packed = message.pack([7, 8, 9]);
      expect(packed.first, MeshBody.magic);
      final (back, audio) = MeshChatBody.unpack(packed);
      expect(fields(back), fields(message));
      expect(audio, [7, 8, 9]);
      // One notification at the 247-byte link (spec §5.22): 244 bytes of payload less the 3-byte piece header.
      expect(packed.length + ChatCrypto.overhead, lessThanOrEqualTo(241));
    },
  );

  test(
    'ids that are not the usual shapes, and text that does not shrink, still read back',
    () {
      const odd = MeshChatBody(
        id: 'ack-1765270000123456',
        conversationId: 'dm-ABCdef', // mixed case: kept as text
        senderId: 'someone@else',
        kind: 'voice',
        body: '🎉',
        createdAt: 0,
        durationMs: 4200,
        waveform: 'AAEC',
        origin: 'local_ai',
      );
      final (back, audio) = MeshChatBody.unpack(odd.pack());
      expect(fields(back), fields(odd));
      expect(audio, isEmpty);
    },
  );

  test('a body from a build before the compact one (JSON) still reads', () {
    final json = utf8.encode(
      jsonEncode({
        'i': 'm-1',
        'c': 'grp-0a1b2c3d4e5f',
        's': 'DTID-0123456789ABCDEF',
        'k': 'text',
        'b': 'hello',
        't': 5,
      }),
    );
    final (back, audio) = MeshChatBody.unpack([
      json.length >> 8,
      json.length & 0xFF,
      ...json,
      1,
      2,
    ]);
    expect(back.body, 'hello');
    expect(back.origin, 'mesh');
    expect(audio, [1, 2]);
  });

  test('a damaged compact body is refused, not misread', () {
    final packed = message.pack();
    expect(
      () => MeshChatBody.unpack(packed.sublist(0, packed.length - 5)),
      throwsA(anything),
    );
  });
}
