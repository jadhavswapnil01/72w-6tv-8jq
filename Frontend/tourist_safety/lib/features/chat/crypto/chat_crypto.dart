import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hash;
import 'package:cryptography/cryptography.dart';

import 'chat_trust.dart';
import 'mesh_body.dart';

/// Encryption for chat that travels phone to phone over Bluetooth (design D4). Online messages
/// go over TLS to the backend and are not wrapped.
///
/// Envelope: `[0] version [1..12] nonce [13..] AES-GCM(ciphertext + tag)`, the conversation's hint as
/// associated data. Group conversations use the group key from the backend (AES-128); direct ones
/// a key both people derive alone: HKDF-SHA256(X25519(mine, theirs), info "saarthi-dm-v1") (AES-256).
abstract final class ChatCrypto {
  static const version = 1;
  static const maxEnvelope = 24 * 1024;

  /// The most a whole message may be (sealed); Bluetooth carries it in pieces of at most 8 KiB.
  static const maxMessage = 96 * 1024;
  static const overhead = 1 + 12 + 16;

  /// 4 bytes that let phones nearby recognise a conversation without learning which one it is.
  static Uint8List hint(List<int> key, DateTime when) {
    final d = when.toUtc();
    final day =
        '${d.year.toString().padLeft(4, '0')}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';
    final mac = hash.Hmac(
      hash.sha256,
      key,
    ).convert([...utf8.encode('hint'), ...utf8.encode(day)]);
    return Uint8List.fromList(mac.bytes.sublist(0, 4));
  }

  static Cipher _cipher(List<int> key) =>
      key.length == 32 ? AesGcm.with256bits() : AesGcm.with128bits();

  static Future<Uint8List> seal(
    List<int> key,
    List<int> plaintext,
    List<int> hint,
  ) async {
    final cipher = _cipher(key);
    final box = await cipher.encrypt(
      plaintext,
      secretKey: SecretKey(key),
      nonce: cipher.newNonce(),
      aad: [version, ...hint],
    );
    return Uint8List.fromList([
      version,
      ...box.nonce,
      ...box.cipherText,
      ...box.mac.bytes,
    ]);
  }

  /// The plaintext, or null when the key or hint is wrong or the envelope was changed.
  static Future<Uint8List?> open(
    List<int> key,
    List<int> envelope,
    List<int> hint,
  ) async {
    if (envelope.length < overhead || envelope[0] != version) return null;
    final box = SecretBox(
      envelope.sublist(13, envelope.length - 16),
      nonce: envelope.sublist(1, 13),
      mac: Mac(envelope.sublist(envelope.length - 16)),
    );
    try {
      return Uint8List.fromList(
        await _cipher(
          key,
        ).decrypt(box, secretKey: SecretKey(key), aad: [version, ...hint]),
      );
    } on SecretBoxAuthenticationError {
      return null;
    }
  }

  /// RFC 5869's salt when none is given: HashLen zero bytes. It derives the same key as an empty
  /// salt (HMAC pads short keys with zeros), but Android's native HMAC, which cryptography_flutter
  /// uses, refuses an empty key.
  static final _defaultSalt = Uint8List(32);

  static Future<Uint8List> directKey(
    SimpleKeyPair mine,
    List<int> theirPublic,
  ) async {
    final shared = await X25519().sharedSecretKey(
      keyPair: mine,
      remotePublicKey: SimplePublicKey(theirPublic, type: KeyPairType.x25519),
    );
    final key = await Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
      secretKey: shared,
      info: utf8.encode('saarthi-dm-v1'),
      nonce: _defaultSalt,
    );
    return Uint8List.fromList(await key.extractBytes());
  }

  /// The backend's id for the direct conversation between two people (server/chat/service.py).
  static String directConversationId(String a, String b) {
    final pair = ([a, b]..sort()).join('|');
    return 'dm-${hash.sha256.convert(utf8.encode(pair)).toString().substring(0, 24)}';
  }

  static String _hex(List<int> b) =>
      b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

  static String _tag(List<int> key, String label) => _hex(
    hash.Hmac(
      hash.sha256,
      key,
    ).convert(utf8.encode('saarthi-auth-v1|$label')).bytes.sublist(0, 8),
  );

  /// Proof (under the key two people share) that [senderId] wrote this message.
  static String messageTag(
    List<int> dmKey,
    String id,
    String conversationId,
    String senderId,
    int createdAt,
    String? body,
  ) => _tag(
    dmKey,
    'msg|$id|$conversationId|$senderId|$createdAt|${hash.sha256.convert(utf8.encode(body ?? ''))}',
  );

  /// "Typing" (or, [stopped], "stopped typing") in the chat beacon (spec §5.21): 4 bytes only members of
  /// [conversationId] can attribute.
  static Uint8List typingTag(
    List<int> key,
    String conversationId,
    String memberId,
    int minute, {
    bool stopped = false,
  }) => Uint8List.fromList(
    hash.Hmac(hash.sha256, key)
        .convert(
          utf8.encode(
            '${stopped ? 'stopped' : 'typing'}|$conversationId|$memberId|$minute',
          ),
        )
        .bytes
        .sublist(0, 4),
  );

  /// A receipt in the chat beacon (spec §5.22): [readerId] has [messageId] ("got"), or has read the conversation up
  /// to it ([read]). Only members of [conversationId] can tell what it says.
  static Uint8List receiptTag(
    List<int> key,
    String conversationId,
    String readerId,
    String messageId, {
    required bool read,
  }) => Uint8List.fromList(
    hash.Hmac(hash.sha256, key)
        .convert(
          utf8.encode(
            '${read ? 'read' : 'got'}|$conversationId|$readerId|$messageId',
          ),
        )
        .bytes
        .sublist(0, 4),
  );

  /// The minute a typing tag belongs to (UTC epoch minutes).
  static int typingMinute(DateTime t) =>
      t.toUtc().millisecondsSinceEpoch ~/ 60000;

  /// Proof that [acker] received [messageId].
  /// Proves a Bluetooth ack came from [acker]: "has it", or with [read] "has read it" (a different tag, so a
  /// delivery ack cannot be turned into a read one).
  static String ackTag(
    List<int> dmKey,
    String messageId,
    String acker, {
    bool read = false,
  }) => _tag(dmKey, '${read ? 'read' : 'ack'}|$messageId|$acker');

  /// Ed25519 signature of [msg] by [k].
  static Future<Uint8List> sign(SimpleKeyPair k, List<int> msg) async =>
      Uint8List.fromList((await Ed25519().sign(msg, keyPair: k)).bytes);

  /// True when [sig] is [pubB64]'s signature of [msg]; false for a wrong key, a changed message or a bad key.
  static Future<bool> verify(
    String pubB64,
    List<int> msg,
    List<int> sig,
  ) async {
    try {
      return await Ed25519().verify(
        msg,
        signature: Signature(
          sig,
          publicKey: SimplePublicKey(
            base64.decode(pubB64),
            type: KeyPairType.ed25519,
          ),
        ),
      );
    } on Object {
      return false;
    }
  }

  /// Names a message on the air: the same for all its pieces (8 bytes).
  static Uint8List itemId(String messageId) => Uint8List.fromList(
    hash.sha256
        .convert(utf8.encode('saarthi-item|$messageId'))
        .bytes
        .sublist(0, 8),
  );

  /// The secret whose reveal ends a direct message on the air. Both people hold the conversation key, so the
  /// receiver can compute it; nobody else can. (Groups never use it: one member's copy must not end the others'.)
  static Uint8List doneSecret(List<int> key, String messageId) =>
      Uint8List.fromList(
        hash.Hmac(hash.sha256, key)
            .convert(utf8.encode('saarthi-done-v1|$messageId'))
            .bytes
            .sublist(0, 16),
      );

  /// What the sender attaches so holders can check a DONE: SHA-256(secret), first 16 bytes.
  static Uint8List doneCommit(List<int> secret) =>
      Uint8List.fromList(hash.sha256.convert(secret).bytes.sublist(0, 16));
}

class MessageTooBig implements Exception {
  const MessageTooBig(this.bytes);
  final int bytes;

  @override
  String toString() =>
      'Message is $bytes bytes; Bluetooth carries at most ${ChatCrypto.maxMessage}';
}

/// A chat message as carried inside an envelope (compact binary body, spec section 5.22; JSON bodies of older
/// builds are still read).
class MeshChatBody {
  const MeshChatBody({
    required this.id,
    required this.conversationId,
    required this.senderId,
    this.senderName,
    required this.kind,
    this.body,
    required this.createdAt,
    this.replyTo,
    this.durationMs,
    this.waveform,
    this.auth,
    this.origin = 'mesh',
    this.cert,
    this.sig,
  });

  /// The sender's certificate and Ed25519 signature (spec section 8): checkable with only the pinned authority key.
  final ChatCert? cert;
  final Uint8List? sig;

  /// What [sig] covers.
  Uint8List signedBytes([List<int> audio = const []]) => signedMessageBytes(
    id: id,
    conversationId: conversationId,
    senderId: senderId,
    createdAt: createdAt,
    kind: kind,
    body: body,
    replyTo: replyTo,
    audio: audio,
  );

  MeshChatBody signedWith(ChatCert cert, Uint8List sig) => MeshChatBody(
    id: id,
    conversationId: conversationId,
    senderId: senderId,
    senderName: senderName,
    kind: kind,
    body: body,
    createdAt: createdAt,
    replyTo: replyTo,
    durationMs: durationMs,
    waveform: waveform,
    auth: auth,
    origin: origin,
    cert: cert,
    sig: sig,
  );

  final String id;
  final String conversationId;
  final String senderId;
  final String? senderName;
  final String kind;
  final String? body;
  final int createdAt;
  final String? replyTo;
  final int? durationMs;
  final String? waveform;
  final Map<String, String>? auth;
  final String origin;

  /// The compact binary body (spec §5.22); throws [MessageTooBig] when the sealed message would exceed 96 KiB.
  Uint8List pack([List<int> audio = const []]) {
    final bytes = MeshBody.encode(this, audio);
    if (bytes.length + ChatCrypto.overhead > ChatCrypto.maxMessage) {
      throw MessageTooBig(bytes.length + ChatCrypto.overhead);
    }
    return bytes;
  }

  /// Reads the compact body, or the JSON body of older builds (its first byte is a length below 0x80).
  static (MeshChatBody, Uint8List) unpack(List<int> data) =>
      data.isNotEmpty && data[0] == MeshBody.magic
      ? MeshBody.decode(data)
      : _unpackJson(data);

  static (MeshChatBody, Uint8List) _unpackJson(List<int> data) {
    final len = (data[0] << 8) | data[1];
    final j = (jsonDecode(utf8.decode(data.sublist(2, 2 + len))) as Map)
        .cast<String, Object?>();
    return (
      MeshChatBody(
        id: j['i']! as String,
        conversationId: j['c']! as String,
        senderId: j['s']! as String,
        senderName: j['n'] as String?,
        kind: j['k']! as String,
        body: j['b'] as String?,
        createdAt: (j['t']! as num).toInt(),
        replyTo: j['r'] as String?,
        durationMs: (j['d'] as num?)?.toInt(),
        waveform: j['w'] as String?,
        auth: (j['a'] as Map?)?.cast<String, String>(),
        origin: (j['o'] as String?) ?? 'mesh',
      ),
      Uint8List.fromList(data.sublist(2 + len)),
    );
  }
}
