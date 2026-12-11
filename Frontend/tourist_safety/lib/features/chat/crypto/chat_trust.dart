// Offline trust for Bluetooth chat (spec section 8).
//
// The server signs a small certificate for each person's public keys; phones pin the server's key once. A message
// carries its sender's certificate and an Ed25519 signature, so any phone can check it with nothing but the pinned
// key, however long it has been offline. A newer certificate seen this way also teaches the phone the person's
// current keys. After a group key change, the server seals the new key to each member; phones carry those over
// Bluetooth so a member who was offline still gets it.
import 'dart:convert';

import 'package:crypto/crypto.dart' as hash;
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

/// The authority's statement: [uid] holds X25519 key [x] and Ed25519 key [e] since [t] (ms).
@immutable
class ChatCert {
  const ChatCert({required this.uid, required this.x, required this.e, required this.t, required this.s});

  final String uid;
  final Uint8List x;
  final Uint8List e;
  final int t;
  final Uint8List s;

  static ChatCert? fromJson(Object? json) {
    if (json is! Map) return null;
    try {
      return ChatCert(
        uid: json['u'] as String,
        x: base64.decode(json['x'] as String),
        e: base64.decode(json['e'] as String),
        t: (json['t'] as num).toInt(),
        s: base64.decode(json['s'] as String),
      );
    } on Object {
      return null;
    }
  }

  Map<String, Object> toJson() =>
      {'u': uid, 'x': base64.encode(x), 'e': base64.encode(e), 't': t, 's': base64.encode(s)};

  /// The bytes the authority signed (its keys as the base64 text it was given).
  Uint8List get _statement =>
      utf8.encode('saarthi-cert-v1|$uid|${base64.encode(x)}|${base64.encode(e)}|$t');

  Future<bool> verify(Uint8List authority) async {
    if (x.length != 32 || e.length != 32 || s.length != 64 || authority.length != 32) return false;
    try {
      return await Ed25519().verify(
        _statement,
        signature: Signature(s, publicKey: SimplePublicKey(authority, type: KeyPairType.ed25519)),
      );
    } on Object {
      return false;
    }
  }
}

/// What a message signature covers: everything a reader relies on, audio by hash.
Uint8List signedMessageBytes({
  required String id,
  required String conversationId,
  required String senderId,
  required int createdAt,
  required String kind,
  String? body,
  String? replyTo,
  List<int> audio = const [],
}) {
  final bodyHash = hash.sha256.convert(utf8.encode(body ?? '')).toString();
  final audioHash = audio.isEmpty ? '' : hash.sha256.convert(audio).toString();
  return utf8.encode(
    'saarthi-msg-v1|$id|$conversationId|$senderId|$createdAt|$kind|${replyTo ?? ''}|$bodyHash|$audioHash',
  );
}

Future<Uint8List> signMessage(SimpleKeyPair signer, Uint8List message) async =>
    Uint8List.fromList((await Ed25519().sign(message, keyPair: signer)).bytes);

/// True when [cert] is the authority's word for [senderId] and [sig] is that key's signature over [message].
Future<bool> verifyMessage({
  required Uint8List authority,
  required ChatCert cert,
  required String senderId,
  required Uint8List message,
  required Uint8List sig,
}) async {
  if (cert.uid != senderId || sig.length != 64) return false;
  if (!await cert.verify(authority)) return false;
  try {
    return await Ed25519().verify(
      message,
      signature: Signature(sig, publicKey: SimplePublicKey(cert.e, type: KeyPairType.ed25519)),
    );
  } on Object {
    return false;
  }
}

/// A group key sealed by the server to one member, carried over Bluetooth by any phone.
@immutable
class SealedGroupKey {
  const SealedGroupKey({
    required this.groupId,
    required this.version,
    required this.to,
    required this.eph,
    required this.ct,
    required this.sig,
  });

  /// Marks a mailbox envelope that holds one of these (they are not encrypted with a conversation key).
  static final Uint8List magic = Uint8List.fromList(utf8.encode('SGK1'));

  final String groupId;
  final int version;
  final String to;
  final Uint8List eph;
  final Uint8List ct;
  final Uint8List sig;

  static SealedGroupKey? fromJson(Object? json) {
    if (json is! Map) return null;
    try {
      return SealedGroupKey(
        groupId: json['g'] as String,
        version: (json['v'] as num).toInt(),
        to: json['to'] as String,
        eph: base64.decode(json['eph'] as String),
        ct: base64.decode(json['ct'] as String),
        sig: base64.decode(json['s'] as String),
      );
    } on Object {
      return null;
    }
  }

  Map<String, Object> toJson() => {
        'g': groupId,
        'v': version,
        'to': to,
        'eph': base64.encode(eph),
        'ct': base64.encode(ct),
        's': base64.encode(sig),
      };

  /// The envelope that carries it: [magic] then the JSON.
  Uint8List toEnvelope() => Uint8List.fromList([...magic, ...utf8.encode(jsonEncode(toJson()))]);

  static SealedGroupKey? fromEnvelope(List<int> envelope) {
    if (envelope.length < 5 || !listEquals(envelope.sublist(0, 4), magic)) return null;
    try {
      return fromJson(jsonDecode(utf8.decode(envelope.sublist(4))));
    } on Object {
      return null;
    }
  }

  /// Checks the authority's signature, then opens it with this member's X25519 key. Null when it is not genuine,
  /// not for this key, or damaged.
  Future<({Uint8List key, int version, List<String> members})?> open({
    required Uint8List authority,
    required SimpleKeyPair mine,
  }) async {
    try {
      final statement = utf8.encode(
        'saarthi-gk-v1|$groupId|$version|$to|${base64.encode(eph)}|${base64.encode(ct)}',
      );
      final genuine = await Ed25519().verify(
        statement,
        signature: Signature(sig, publicKey: SimplePublicKey(authority, type: KeyPairType.ed25519)),
      );
      if (!genuine || ct.length < 12 + 16) return null;
      final shared = await X25519().sharedSecretKey(
        keyPair: mine,
        remotePublicKey: SimplePublicKey(eph, type: KeyPairType.x25519),
      );
      final aes = await Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
        secretKey: shared,
        nonce: eph,
        info: utf8.encode('saarthi-gk-v1'),
      );
      final nonce = ct.sublist(0, 12);
      final body = ct.sublist(12, ct.length - 16);
      final mac = ct.sublist(ct.length - 16);
      final plain = await AesGcm.with256bits().decrypt(
        SecretBox(body, nonce: nonce, mac: Mac(mac)),
        secretKey: aes,
        aad: utf8.encode('$groupId|$version|$to'),
      );
      final j = (jsonDecode(utf8.decode(plain)) as Map).cast<String, Object?>();
      if (j['g'] != groupId || (j['v'] as num).toInt() != version) return null;
      return (
        key: base64.decode(j['k'] as String),
        version: version,
        members: [for (final m in (j['m'] as List? ?? const [])) '$m'],
      );
    } on Object {
      return null;
    }
  }
}
