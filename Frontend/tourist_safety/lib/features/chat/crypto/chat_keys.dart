import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

import '../mentions.dart' show ChatPerson;
import 'chat_crypto.dart';
import 'chat_trust.dart';

/// What lets this phone check Bluetooth chat with no network (spec section 8).
class ChatTrustSet {
  const ChatTrustSet({
    this.authority,
    this.signer,
    this.myCert,
    this.identity,
    this.certs = const {},
    this.older = const {},
    this.versions = const {},
    this.rosters = const {},
    this.bundles = const [],
  });

  /// The pinned authority key (null until this phone has seen it once online).
  final Uint8List? authority;

  /// Signs this user's messages; [myCert] vouches for its public half.
  final SimpleKeyPair? signer;
  final ChatCert? myCert;

  /// This user's X25519 pair: opens group keys sealed to them.
  final SimpleKeyPair? identity;

  /// The newest certificate known for each person.
  final Map<String, ChatCert> certs;

  /// Older keys of each group (newest first), still opened: members offline during a change keep using them.
  final Map<String, List<Uint8List>> older;

  /// The current key version of each group.
  final Map<String, int> versions;

  /// Each group's members by the newest list the server signed or sent.
  final Map<String, Set<String>> rosters;

  /// New group keys sealed to members, for this phone to carry to whoever was offline.
  final List<SealedGroupKey> bundles;
}

/// The keys for every conversation this phone can have over Bluetooth: each group (group key from the
/// backend) and a direct conversation with each fellow member who has published an X25519 key.
///
/// Routing lanes: a direct conversation between two people who share a group is *routed* in that group's
/// lane: its envelope is sealed with the pairwise key (only the two can read it) but carries the group's
/// hint, so every group member's phone fetches and passes it on without being able to read it. Direct
/// conversations without a shared group keep their own hint (neighbours only).
class ChatKeys {
  ChatKeys._(
    this.meId,
    this._keys,
    this._names,
    this._groups, [
    this._members = const {},
    this._lanes = const {},
    this._peers = const {},
    this.trust = const ChatTrustSet(),
  ]);

  static final empty = ChatKeys._('', const {}, const {}, const {});

  final String meId;
  final ChatTrustSet trust;

  /// [b] with this user's certificate and signature, when this phone holds both (else [b] as it is).
  Future<MeshChatBody> sign(MeshChatBody b, [List<int> audio = const []]) async {
    final signer = trust.signer, cert = trust.myCert;
    if (signer == null || cert == null) return b;
    return b.signedWith(cert, await signMessage(signer, b.signedBytes(audio)));
  }

  /// For a signed body: whether it checks out with the pinned authority key, and a certificate for its sender
  /// newer than the one this phone holds (to learn their current keys).
  Future<({bool ok, ChatCert? newer})> checkSigned(MeshChatBody b, [List<int> audio = const []]) async {
    final authority = trust.authority, cert = b.cert, sig = b.sig;
    if (authority == null || cert == null || sig == null) return (ok: false, newer: null);
    final ok = await verifyMessage(
      authority: authority,
      cert: cert,
      senderId: b.senderId,
      message: b.signedBytes(audio),
      sig: sig,
    );
    if (!ok || b.senderId == meId) return (ok: ok, newer: null);
    final known = trust.certs[b.senderId];
    final newer = known == null || cert.t > known.t ? cert : null;
    return (ok: true, newer: newer);
  }

  /// Whether [touristId] is in [groupId] by the newest member list this phone has.
  bool inRoster(String groupId, String touristId) {
    final roster = trust.rosters[groupId];
    if (roster != null) return roster.contains(touristId);
    return membersOf(groupId).any((p) => p.id == touristId);
  }

  /// Conversation id -> key.
  final Map<String, Uint8List> _keys;
  final Map<String, String> _names;
  final Set<String> _groups;

  /// Group id -> its members (me included), in the backend's order.
  final Map<String, List<ChatPerson>> _members;

  /// Direct conversation id -> the group whose hint routes it.
  final Map<String, String> _lanes;

  /// Direct conversation id -> the other person.
  final Map<String, String> _peers;

  static Future<ChatKeys> build({
    required String meId,
    required SimpleKeyPair identity,
    required Map<String, Object?> peers,
    SimpleKeyPair? signer,
    ChatCert? myCert,
    Uint8List? authority,
    String? myName,
  }) async {
    final certs = <String, ChatCert>{};
    final older = <String, List<Uint8List>>{};
    final versions = <String, int>{};
    final rosters = <String, Set<String>>{};
    final bundles = <SealedGroupKey>[];
    final keys = <String, Uint8List>{};
    final names = <String, String>{
      // The server lists everyone but me; my own name goes out with my Bluetooth messages (else "Someone").
      if (myName != null && myName.trim().isNotEmpty) meId: myName.trim(),
    };
    final groups = <String>{};
    final members = <String, List<ChatPerson>>{};
    final pubs = <String, Uint8List>{};
    final lanes = <String, String>{};
    final peerOf = <String, String>{};
    for (final g
        in ((peers['groups'] as List?) ?? const [])
            .cast<Map<String, Object?>>()) {
      final id = g['group_id'] as String?;
      final key = g['group_key'] as String?;
      if (id != null && key != null) {
        try {
          keys[id] = base64.decode(key);
          groups.add(id);
        } on FormatException {
          debugPrint('[chat] bad key for group $id');
        }
      }
      if (id != null) {
        versions[id] = (g['key_version'] as num?)?.toInt() ?? 1;
        older[id] = [
          for (final o in ((g['older_keys'] as List?) ?? const []).cast<Map<String, Object?>>())
            if (o['key'] case final String k) base64.decode(k),
        ];
        if (g['member_ids'] case final List ids) rosters[id] = {for (final m in ids) '$m'};
        for (final b in (g['key_bundles'] as List?) ?? const []) {
          if (SealedGroupKey.fromJson(b) case final sealed?) bundles.add(sealed);
        }
      }
      for (final m
          in ((g['members'] as List?) ?? const [])
              .cast<Map<String, Object?>>()) {
        final who = '${m['tourist_id']}';
        names[who] = (m['name'] as String?) ?? names[who] ?? 'Group member';
        if (id != null)
          (members[id] ??= []).add(ChatPerson(id: who, name: names[who]!));
        if (who != meId && id != null) {
          final dm = ChatCrypto.directConversationId(meId, who);
          peerOf.putIfAbsent(dm, () => who);
          if (groups.contains(id)) lanes.putIfAbsent(dm, () => id);
        }
        if (ChatCert.fromJson(m['cert']) case final cert? when cert.uid == who) {
          if ((certs[who]?.t ?? -1) < cert.t) certs[who] = cert;
        }
        final pub = m['x25519_pub'] as String?;
        if (who != meId && pub != null && !pubs.containsKey(who)) {
          try {
            pubs[who] = base64.decode(pub);
          } on FormatException {
            debugPrint('[chat] bad public key for $who');
          }
        }
      }
    }
    for (final e in pubs.entries) {
      keys[ChatCrypto.directConversationId(meId, e.key)] =
          await ChatCrypto.directKey(identity, e.value);
    }
    // A certificate only counts for the keys this phone really uses: a stale one would make every signature fail.
    ChatCert? mine = myCert;
    if (mine != null && signer != null) {
      final x = (await identity.extractPublicKey()).bytes;
      final e = (await signer.extractPublicKey()).bytes;
      if (!listEquals(mine.x, x) || !listEquals(mine.e, e)) mine = null;
    }
    return ChatKeys._(
      meId,
      keys,
      names,
      groups,
      members,
      lanes,
      peerOf,
      ChatTrustSet(
        authority: authority,
        signer: signer,
        myCert: mine,
        identity: identity,
        certs: certs,
        older: older,
        versions: versions,
        rosters: rosters,
        bundles: bundles,
      ),
    );
  }

  Iterable<String> get conversationIds => _keys.keys;

  Uint8List? keyFor(String conversationId) => _keys[conversationId];

  /// The key whose hint names [conversationId] on the air (its group's, for a routed direct conversation).
  Uint8List? hintKeyFor(String conversationId) {
    final lane = _lanes[conversationId];
    return (lane == null ? null : _keys[lane]) ?? _keys[conversationId];
  }

  bool isGroup(String conversationId) => _groups.contains(conversationId);

  String? nameOf(String touristId) => _names[touristId];

  /// A group's members, me included (empty when the group is unknown).
  List<ChatPerson> membersOf(String groupId) => _members[groupId] ?? const [];

  /// The key I share with [peerId] (null until both of us have published a key and I have synced it).
  Uint8List? dmKeyWith(String peerId) =>
      _keys[ChatCrypto.directConversationId(meId, peerId)];

  /// Everyone in [conversationId] but me: a group's other members, or the other person.
  List<String> othersIn(String conversationId) => _recipientsOf(conversationId);

  List<String> _recipientsOf(String conversationId) {
    if (_groups.contains(conversationId))
      return [
        for (final p in membersOf(conversationId))
          if (p.id != meId) p.id,
      ];
    final peer = _peers[conversationId];
    return peer == null ? const [] : [peer];
  }

  /// Per-recipient proof that a message really came from me: HMAC under the key I share with that person.
  /// Without it any group member could put someone else's id in a group envelope (the group key is shared).
  Map<String, String> authTagsFor(
    String conversationId, {
    required String messageId,
    required int createdAt,
    String? body,
  }) {
    final out = <String, String>{};
    for (final r in _recipientsOf(conversationId)) {
      final dm = dmKeyWith(r);
      if (dm != null)
        out[r] = ChatCrypto.messageTag(
          dm,
          messageId,
          conversationId,
          meId,
          createdAt,
          body,
        );
    }
    return out;
  }

  /// False only when I can check the sender and the proof is missing or wrong. With no pairwise key
  /// (a member who has not published one) the sender cannot be checked and the message is accepted.
  bool verifySender(MeshChatBody b) {
    if (b.senderId == meId) return true;
    final dm = dmKeyWith(b.senderId);
    if (dm == null) return true;
    final tag = b.auth?[meId];
    return tag != null &&
        tag ==
            ChatCrypto.messageTag(
              dm,
              b.id,
              b.conversationId,
              b.senderId,
              b.createdAt,
              b.body,
            );
  }

  /// The proof that [acker] received [messageId] (checked by the message's sender).
  bool verifyAck(
    String acker,
    String messageId,
    String? tag, {
    bool read = false,
  }) {
    if (acker == meId) return false;
    final dm = dmKeyWith(acker);
    if (dm == null) return true;
    return tag != null &&
        tag == ChatCrypto.ackTag(dm, messageId, acker, read: read);
  }

  /// Yesterday's, today's and tomorrow's hints for every conversation (what the native scanner listens for).
  /// Yesterday is needed: items live up to 24 h, so one queued before UTC midnight carries yesterday's hint.
  Future<List<Uint8List>> hints(DateTime now) async {
    final out = <String, Uint8List>{};
    for (final id in _keys.keys) {
      final key = hintKeyFor(id);
      if (key == null) continue;
      for (final d in const [-1, 0, 1]) {
        final h = ChatCrypto.hint(key, now.add(Duration(days: d)));
        out[base64.encode(h)] = h;
      }
    }
    // Older group keys too: a member still on one sends under it, and new keys sealed for them ride under it.
    for (final keys in trust.older.values) {
      for (final key in keys) {
        for (final d in const [-1, 0, 1]) {
          final h = ChatCrypto.hint(key, now.add(Duration(days: d)));
          out[base64.encode(h)] = h;
        }
      }
    }
    return out.values.toList();
  }

  /// Every conversation a hint may name (yesterday, today, tomorrow: clocks differ). Several can share a hint
  /// (a group and its routed direct conversations): the caller tries each key.
  List<({String conversationId, Uint8List key})> candidates(
    List<int> hint,
    DateTime around,
  ) {
    final out = <({String conversationId, Uint8List key})>[];
    bool hinted(Uint8List hk) => const [0, -1, 1].any(
          (d) => listEquals(ChatCrypto.hint(hk, around.add(Duration(days: d))), hint),
        );
    // A group's older keys: the envelope may be from a member who has not got the newest key yet.
    for (final e in trust.older.entries) {
      for (final k in e.value) {
        if (hinted(k)) out.add((conversationId: e.key, key: k));
      }
    }
    for (final e in _keys.entries) {
      final hk = hintKeyFor(e.key);
      if (hk == null) continue;
      final match = const [0, -1, 1].any(
        (d) => listEquals(
          ChatCrypto.hint(hk, around.add(Duration(days: d))),
          hint,
        ),
      );
      if (match) out.add((conversationId: e.key, key: e.value));
    }
    return out;
  }

  ({String conversationId, Uint8List key})? resolve(
    List<int> hint,
    DateTime around,
  ) => candidates(hint, around).firstOrNull;
}
