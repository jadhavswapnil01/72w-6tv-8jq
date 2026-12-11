import 'dart:async';
import 'dart:convert';
import 'dart:io' show File;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:saarthi_core/saarthi_core.dart';

import '../crypto/chat_crypto.dart';
import '../crypto/chat_keys.dart';
import '../crypto/chat_trust.dart';
import '../data/chat_models.dart';
import 'fragments.dart';

/// The native mailbox: serves envelopes to phones nearby and hands over what it fetched.
abstract interface class ChatMailboxPort {
  /// Serves [envelope] for [ttl], to be passed on by receivers while [hops] allow. Throws
  /// PlatformException('radio-unavailable') when Bluetooth chat cannot run in the background right now.
  Future<String> queue(
    Uint8List envelope,
    Uint8List hint, {
    required Duration ttl,
    required int hops,
  });

  /// Chat v3: one piece of a message, with what the carriers need to know about it. Returns its mailbox id.
  Future<String> queueItem(
    Uint8List envelope,
    Uint8List hint, {
    required Duration ttl,
    required int hops,
    required Uint8List itemId,
    required Uint8List doneCommit,
    required int fragIndex,
    required int fragCount,
  });

  /// The receiver has the item: reveal the secret so every phone carrying it lets go.
  Future<void> publishDone(Uint8List itemId, Uint8List secret);

  /// Takes items off the air (acknowledged, delivered, cancelled).
  Future<void> cancel(List<String> meshIds);

  Future<List<ChatEnvelope>> drain();

  /// Keep the radio listening (this phone is offline and in conversations): a mesh-only service.
  Future<void> setListening(bool active);

  /// This phone's "typing" tag in the chat beacon, or null to take it off (spec §5.21).
  Future<void> setTyping(Uint8List? tag);

  /// A receipt tag in the chat beacon for a few seconds (spec §5.22).
  Future<void> setReceipt(Uint8List tag);
}

class DeviceMailboxPort implements ChatMailboxPort {
  const DeviceMailboxPort();

  @override
  Future<String> queue(
    Uint8List envelope,
    Uint8List hint, {
    required Duration ttl,
    required int hops,
  }) => SaarthiCore.queueChatEnvelope(
    envelope,
    hint,
    ttlSeconds: ttl.inSeconds,
    hops: hops,
  );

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
  }) => SaarthiCore.queueChatItem(
    envelope,
    ChatItemMeta(
      tag: hint,
      itemId: itemId,
      doneCommit: doneCommit,
      ttlSeconds: ttl.inSeconds,
      hops: hops,
      budget: 0,
      kind: 0,
      fragIndex: fragIndex,
      fragCount: fragCount,
    ),
  );

  @override
  Future<void> publishDone(Uint8List itemId, Uint8List secret) =>
      SaarthiCore.publishDone(itemId, secret);

  @override
  Future<void> cancel(List<String> meshIds) =>
      SaarthiCore.cancelChatEnvelopes(meshIds);

  @override
  Future<List<ChatEnvelope>> drain() => SaarthiCore.drainChatInbox();

  @override
  Future<void> setListening(bool active) =>
      SaarthiCore.setChatListening(active);

  @override
  Future<void> setTyping(Uint8List? tag) => SaarthiCore.setChatTyping(tag);

  @override
  Future<void> setReceipt(Uint8List tag) => SaarthiCore.setChatReceipt(tag);
}

/// Members that acknowledged messages (each ack already checked against the pairwise key when possible):
/// they have them, or with [read] they have read them.
class MeshAck {
  const MeshAck({
    required this.conversationId,
    required this.from,
    required this.messageIds,
    this.read = false,
    this.have = const {},
  });

  /// Who the acker says has each message (bits over the conversation's members, see HaveSet); empty from an older app.
  final Map<String, Uint8List> have;

  final String conversationId;
  final String from;
  final List<String> messageIds;
  final bool read;
}

/// Someone nearby is typing in a conversation ([on]), or just stopped: whose a beacon's tag is (spec §5.21).
typedef MeshTyping = ({
  String conversationId,
  String from,
  String? name,
  bool on,
});

/// What phones nearby delivered: messages and acknowledgements of ours.
class MeshInbound {
  const MeshInbound(this.messages, this.acks);

  static const none = MeshInbound([], []);

  final List<ChatMessage> messages;
  final List<MeshAck> acks;
}

/// Chat over Bluetooth (design D4, protocol v2).
///
/// Reliability, in TCP terms: a message stays in the sender's mailbox (its "send buffer", up to 24 h) and is
/// re-announced by the beacon; neighbours pull it (retransmission is pull-based, so no polling storm).
/// Receivers acknowledge with a small, batched `ack` envelope that travels the same lanes; the sender stops
/// when the DM peer / every group member has acknowledged (or the server reported delivery), see
/// ChatRepository.noteReceipt. Relays only get what is left of the sender's life, and a hop budget.
class MeshChatTransport {
  MeshChatTransport({
    required this.keys,
    required this.port,
    required this.readFile,
    required this.saveAudio,
    this.onQueued,
    this.onWait,
    this.bluetoothOn,
    this.haveBits,
    this.onCert,
    this.onGroupKey,
    this.parkFile,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// The have-set (HaveSet bits) this phone knows for a message, to go out with its acks (chat v3).
  final Future<Uint8List?> Function(String messageId)? haveBits;

  /// Where envelopes waiting for keys are kept across restarts (the native inbox is drained once read).
  final File? parkFile;

  /// A newer certificate for someone, learned from a message that checked out: their keys changed.
  final Future<void> Function(ChatCert cert)? onCert;

  /// A new group key sealed to this user arrived over Bluetooth (already verified and opened).
  final Future<void> Function(String groupId, int version, Uint8List key, List<String> members)? onGroupKey;

  /// Puts a sealed group key on the air for the member it is for, under the hint of the key they still hold.
  /// Under every older key's hint: the member may be more than one change behind.
  Future<bool> carry(SealedGroupKey bundle) async {
    final k = keys();
    final old = k.trust.older[bundle.groupId];
    if (old == null || old.isEmpty) return false;
    var any = false;
    for (final key in old) {
      final hint = ChatCrypto.hint(key, _now());
      try {
        await port.queue(bundle.toEnvelope(), hint, ttl: messageTtl, hops: messageHops);
        any = true;
      } on PlatformException catch (e) {
        debugPrint('[chat] group key not put on the air: ${e.code}');
      }
    }
    return any;
  }

  static const messageTtl = Duration(hours: 24);
  static const messageHops = 4;
  static const voiceHops = 2;
  // An ack matters while its sender is around; long-lived acks only kept radios busy (device run 2026-12-10).
  static const ackTtl = Duration(minutes: 30);
  static const ackHops = 2;
  static const maxAcksPerEnvelope = 20;

  /// Whose each typing tag is, for the minutes around now: built once a minute (or when the keys change).
  ({int minute, ChatKeys keys, Map<String, MeshTyping> tags})? _typingTags;

  /// "Stopped" stays in the beacon this long, so phones nearby hear it and drop the dots at once; then the
  /// beacon goes quiet.
  static const stoppedHold = Duration(seconds: 2);
  Timer? _stoppedOff;

  final ChatKeys Function() keys;
  final ChatMailboxPort port;
  final Future<Uint8List?> Function(String path) readFile;

  /// Stores a received voice note; returns its path.
  final Future<String> Function(String messageId, Uint8List audio) saveAudio;

  /// Told which native mailbox item carries which message (needed to cancel it later).
  final void Function(String messageId, String meshId)? onQueued;
  final DateTime Function() _now;

  /// Told when a message starts or stops waiting, and why (the bubble explains it).
  final void Function(String messageId, WaitReason? why)? onWait;

  /// Whether Bluetooth is on right now; null when unknown.
  final Future<bool> Function()? bluetoothOn;

  /// Why each message that last answered [SendOutcome.waitForNetwork] is waiting (the UI explains it, Task 31).
  final _waitReasons = <String, WaitReason>{};
  WaitReason? waitReasonOf(String messageId) => _waitReasons[messageId];

  SendOutcome _wait(String messageId, WaitReason why) {
    _waitReasons[messageId] = why;
    onWait?.call(messageId, why);
    return SendOutcome.waitForNetwork;
  }

  final _assembler = FragmentAssembler();
  final _queuedWhileOff = <String>{};

  Future<SendOutcome> send(ChatMessage m) async {
    _waitReasons.remove(m.id);
    onWait?.call(m.id, null);
    final k = keys();
    final key = k.keyFor(m.conversationId);
    if (key == null) {
      return _wait(m.id, WaitReason.noKey); // no key yet: the internet carries it (and new keys retry it)
    }
    var audio = Uint8List(0);
    if (m.kind == ChatKind.voice) {
      final path = m.mediaPath;
      final bytes = path == null ? null : await readFile(path);
      if (bytes == null) return SendOutcome.waitForNetwork;
      audio = bytes;
    }
    final Uint8List packed;
    try {
      packed = (await k.sign(MeshChatBody(
        id: m.id,
        conversationId: m.conversationId,
        senderId: m.senderId,
        senderName: k.nameOf(m.senderId),
        kind: m.kind.name,
        body: m.body,
        createdAt: m.createdAt,
        replyTo: m.replyTo,
        durationMs: m.durationMs,
        waveform: m.waveform,
        origin: m.origin == ChatOrigin.localAi
            ? ChatOrigin.localAi.wire
            : ChatOrigin.mesh.wire,
        auth: k.authTagsFor(
          m.conversationId,
          messageId: m.id,
          createdAt: m.createdAt,
          body: m.body,
        ),
      ), audio)).pack(audio);
    } on MessageTooBig catch (e) {
      debugPrint('[chat] ${m.id} waits for the internet: $e');
      return _wait(m.id, WaitReason.tooBig); // e.g. a long recording made while online
    }
    final hint = ChatCrypto.hint(k.hintKeyFor(m.conversationId) ?? key, _now());
    // Bluetooth off: the message is put in the mailbox once (it goes out the moment Bluetooth is back) but the
    // sender is told honestly that nothing is going out now.
    final btOff = await bluetoothOn?.call().catchError((Object _) => true) == false;
    if (btOff && _queuedWhileOff.contains(m.id)) return _wait(m.id, WaitReason.bluetoothOff);
    try {
      final pieces = FragmentSplitter.split(await ChatCrypto.seal(key, packed, hint));
      final itemId = ChatCrypto.itemId(m.id);
      // A direct message ends when its receiver says so; a group's when the relay tracker sees that everyone has it.
      final commit = ChatCrypto.doneCommit(ChatCrypto.doneSecret(key, m.id));
      for (var i = 0; i < pieces.length; i++) {
        await port.queueItem(
          pieces[i],
          hint,
          ttl: messageTtl,
          hops: m.kind == ChatKind.voice ? voiceHops : messageHops,
          itemId: itemId,
          doneCommit: commit,
          fragIndex: i,
          fragCount: pieces.length,
        );
      }
      onQueued?.call(m.id, _hex(itemId)); // cancelling by item id takes every piece off the air
      if (btOff) {
        _queuedWhileOff.add(m.id);
        return _wait(m.id, WaitReason.bluetoothOff);
      }
      _queuedWhileOff.remove(m.id);
    } on PlatformException catch (e) {
      debugPrint('[chat] ${m.id} not put on the air: ${e.code}');
      final off = await bluetoothOn?.call().catchError((Object _) => true) == false;
      return _wait(m.id, off ? WaitReason.bluetoothOff : WaitReason.needsAppOrProtection); // honest: nothing is being broadcast
    }
    return SendOutcome.queuedNearby;
  }

  /// Acknowledges messages received over Bluetooth: one small envelope per up to 20 messages. With [read],
  /// says they were read (each entry carries `r`, which an older app reads as a plain ack). True when every
  /// envelope went on the air.
  Future<bool> sendAck(
    String conversationId,
    List<({String id, String senderId})> items, {
    bool read = false,
  }) async {
    final k = keys();
    final key = k.keyFor(conversationId);
    if (key == null) return false;
    var all = true;
    for (var i = 0; i < items.length; i += maxAcksPerEnvelope) {
      final chunk = items.skip(i).take(maxAcksPerEnvelope);
      final list = [
        for (final it in chunk)
          {
            'i': it.id,
            if (read) 'r': 1,
            if (await haveBits?.call(it.id) case final bits? when bits.isNotEmpty) 'h': base64.encode(bits),
            if (k.dmKeyWith(it.senderId) case final dm?)
              't': ChatCrypto.ackTag(dm, it.id, k.meId, read: read),
          },
      ];
      final at = _now();
      final packed = (await k.sign(MeshChatBody(
        id: 'ack-${at.microsecondsSinceEpoch}',
        conversationId: conversationId,
        senderId: k.meId,
        kind: 'ack',
        body: jsonEncode(list),
        createdAt: at.millisecondsSinceEpoch,
      ))).pack();
      final hint = ChatCrypto.hint(k.hintKeyFor(conversationId) ?? key, at);
      try {
        await port.queue(
          await ChatCrypto.seal(key, packed, hint),
          hint,
          ttl: ackTtl,
          hops: ackHops,
        );
      } on PlatformException catch (e) {
        debugPrint('[chat] ack not put on the air: ${e.code}');
        all = false;
      }
    }
    return all;
  }

  /// Says in this phone's beacon that the user is typing in [conversationId] ([on]), or that they stopped:
  /// "stopped" for [stoppedHold], then nothing (spec §5.21). No mailbox item and no connection: phones
  /// nearby read it from the advert.
  Future<void> setTyping(String conversationId, {required bool on}) async {
    _stoppedOff?.cancel();
    _stoppedOff = null;
    final k = keys();
    final key = k.hintKeyFor(conversationId);
    try {
      if (key == null) {
        if (!on) await port.setTyping(null);
        return;
      }
      await port.setTyping(
        ChatCrypto.typingTag(
          key,
          conversationId,
          k.meId,
          ChatCrypto.typingMinute(_now()),
          stopped: !on,
        ),
      );
      if (!on) {
        _stoppedOff = Timer(stoppedHold, () {
          _stoppedOff = null;
          unawaited(port.setTyping(null).catchError((Object _) {}));
        });
      }
    } on PlatformException catch (e) {
      debugPrint('[chat] typing not put on the air: ${e.code}');
    }
  }

  /// Says in this phone's beacon that it has [messageId] of [conversationId], or ([read]) that the user has read the
  /// conversation up to it (spec §5.22): the sender's phone hears it in a second or so, with no connection. The
  /// mailbox ack still goes, for phones that miss it.
  Future<void> setReceipt(
    String conversationId,
    String messageId, {
    required bool read,
  }) async {
    final k = keys();
    final key = k.hintKeyFor(conversationId);
    if (key == null) return;
    try {
      await port.setReceipt(
        ChatCrypto.receiptTag(
          key,
          conversationId,
          k.meId,
          messageId,
          read: read,
        ),
      );
    } on PlatformException catch (e) {
      debugPrint('[chat] receipt not put on the air: ${e.code}');
    }
  }

  /// Who a typing tag heard in a beacon belongs to, among the members of this phone's conversations (this
  /// minute, the one before and the one after, for clocks a little apart). Null for anyone else's.
  MeshTyping? typingFromTag(List<int> tag) {
    if (tag.length != 4) return null;
    final k = keys();
    final minute = ChatCrypto.typingMinute(_now());
    var table = _typingTags;
    if (table == null || table.minute != minute || !identical(table.keys, k)) {
      final tags = <String, MeshTyping>{};
      for (final cid in k.conversationIds) {
        final key = k.hintKeyFor(cid);
        if (key == null) continue;
        for (final member in k.othersIn(cid)) {
          final name = k.nameOf(member);
          for (final m in [minute - 1, minute, minute + 1]) {
            for (final on in [true, false]) {
              tags[_hex(
                ChatCrypto.typingTag(key, cid, member, m, stopped: !on),
              )] = (
                conversationId: cid,
                from: member,
                name: name,
                on: on,
              );
            }
          }
        }
      }
      _typingTags = table = (minute: minute, keys: k, tags: tags);
    }
    return table.tags[_hex(tag)];
  }

  static String _hex(List<int> b) =>
      b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

  /// Opens what phones nearby delivered. Native has already passed relayable items on; envelopes that no
  /// key opens are dropped.
  /// Envelopes for this phone that the keys it holds could not open or vouch for: the sender's key changed
  /// and this phone has not synced it yet. Kept (not dropped) and tried again whenever the keys change, so a
  /// message that arrived over Bluetooth before the key did still shows once it can be checked.
  final List<({ChatEnvelope env, ChatKeys keys, DateTime at})> _parked = [];
  static const _parkFor = Duration(days: 7);
  static const _parkMax = 200;
  bool _parkLoaded = false;

  Future<void> _loadParked() async {
    _parkLoaded = true;
    final f = parkFile;
    if (f == null || !await f.exists()) return;
    try {
      for (final e in (jsonDecode(await f.readAsString()) as List).cast<Map>()) {
        _parked.add((
          env: ChatEnvelope(
            envelope: base64.decode(e['e'] as String),
            hint: base64.decode(e['h'] as String),
            receivedAtMs: (e['r'] as num).toInt(),
            itemId: Uint8List(0),
            fragIndex: 0,
            fragCount: 1,
            doneCommit: Uint8List(0),
          ),
          keys: ChatKeys.empty, // never the current keys: tried on the next pass
          at: DateTime.fromMillisecondsSinceEpoch((e['a'] as num).toInt()),
        ));
      }
    } on Object catch (e) {
      debugPrint('[chat] parked envelopes unreadable, starting fresh: $e');
    }
  }

  Future<void> _saveParked() async {
    final f = parkFile;
    if (f == null) return;
    try {
      await f.writeAsString(jsonEncode([
        for (final p in _parked)
          {
            'e': base64.encode(p.env.envelope),
            'h': base64.encode(p.env.hint),
            'r': p.env.receivedAtMs,
            'a': p.at.millisecondsSinceEpoch,
          },
      ]));
    } on Object catch (e) {
      debugPrint('[chat] parked envelopes not saved: $e');
    }
  }

  Future<MeshInbound> receive() async {
    if (!_parkLoaded) await _loadParked();
    final k = keys();
    final messages = <ChatMessage>[];
    final acks = <MeshAck>[];
    final now = _now();
    final before = _parked.length;
    _parked.removeWhere((p) => now.difference(p.at) > _parkFor);
    var parkChanged = _parked.length != before;
    // Parked under older keys: worth another try now.
    final retry = [for (final p in _parked) if (!identical(p.keys, k)) p];
    _parked.removeWhere((p) => !identical(p.keys, k));
    if (retry.isNotEmpty) parkChanged = true;
    final drained = await port.drain();
    var opened = 0, parked = 0;
    for (final (env, firstSeen) in [
      for (final p in retry) (p.env, p.at),
      for (final e in drained)
        if (_whole(e) case final whole?) (whole, now),
    ]) {
      final why = await _openOne(env, k, messages, acks);
      if (why == null) {
        opened++;
        continue;
      }
      if (why == 'not for us') continue;
      parked++;
      debugPrint('[chat] nearby envelope parked: $why');
      _parked.add((env: env, keys: k, at: firstSeen));
      parkChanged = true;
    }
    if (_parked.length > _parkMax) _parked.removeRange(0, _parked.length - _parkMax);
    if (parkChanged) await _saveParked();
    if (drained.isNotEmpty || retry.isNotEmpty) {
      debugPrint('[chat] nearby: ${drained.length} new, ${retry.length} retried, $opened opened, $parked waiting for keys');
    }
    return MeshInbound(messages, acks);
  }

  /// [e] as one envelope: itself, or the whole message once its last piece has arrived (null until then).
  ChatEnvelope? _whole(ChatEnvelope e) {
    if (e.fragCount <= 1) return e;
    final whole = _assembler.add(_hex(e.itemId), e.fragIndex, e.fragCount, e.envelope);
    if (whole == null) return null;
    return ChatEnvelope(
      envelope: whole,
      hint: e.hint,
      receivedAtMs: e.receivedAtMs,
      itemId: e.itemId,
      fragIndex: 0,
      fragCount: 1,
      doneCommit: e.doneCommit,
    );
  }

  /// Opens one envelope into [messages] / [acks]. Null when it was handled; otherwise why it could not be.
  Future<String?> _openOne(ChatEnvelope env, ChatKeys k, List<ChatMessage> messages, List<MeshAck> acks) async {
    if (SealedGroupKey.fromEnvelope(env.envelope) case final sealed?) return _openSealed(sealed, k);
    final candidates = k.candidates(env.hint, _now());
    if (candidates.isEmpty) return 'not for us';
    {
      for (final c in candidates) {
        final plain = await ChatCrypto.open(c.key, env.envelope, env.hint);
        if (plain == null) continue; // another conversation sharing this hint
        try {
          final (body, audio) = MeshChatBody.unpack(plain);
          if (body.conversationId != c.conversationId) return 'not for us'; // misrouted: never valid
          // Under an older group key: only from someone still in the group (a removed member keeps the old key).
          final olderKey = k.isGroup(c.conversationId) && !listEquals(k.keyFor(c.conversationId), c.key);
          if (olderKey && !k.inRoster(c.conversationId, body.senderId)) return 'not for us';
          // Signed (spec section 8): checkable with the pinned authority key alone, whatever keys are cached.
          var signedOk = false;
          if (body.sig != null) {
            final check = await k.checkSigned(body, audio);
            if (!check.ok && k.trust.authority != null) {
              return 'signature from ${body.senderId} does not check out';
            }
            signedOk = check.ok;
            if (check.newer case final cert?) await onCert?.call(cert);
          }
          // A direct message that reached its person: tell every phone still carrying it to stop.
          if (env.doneCommit.isNotEmpty &&
              env.itemId.length == 8 &&
              body.senderId != k.meId &&
              !k.isGroup(c.conversationId)) {
            final secret = ChatCrypto.doneSecret(c.key, body.id);
            if (listEquals(ChatCrypto.doneCommit(secret), env.doneCommit)) {
              unawaited(port.publishDone(env.itemId, secret).catchError((Object _) {}));
            }
          }
          if (body.kind == 'ack') {
            final have = <String>[], read = <String>[];
            final bitsOf = <String, Uint8List>{};
            var unverified = 0;
            for (final e
                in (jsonDecode(body.body ?? '[]') as List)
                    .cast<Map<String, dynamic>>()) {
              final id = e['i'] as String?;
              final isRead = e['r'] == 1;
              if (id != null &&
                  (signedOk || k.verifyAck(
                    body.senderId,
                    id,
                    e['t'] as String?,
                    read: isRead,
                  ))) {
                (isRead ? read : have).add(id);
                if (e['h'] is String) {
                  try {
                    bitsOf[id] = base64.decode(e['h'] as String);
                  } on FormatException {
                    // an unreadable bitmap is ignored: the ack itself still counts
                  }
                }
              } else if (id != null) {
                unverified++;
              }
            }
            if (have.isNotEmpty)
              acks.add(
                MeshAck(
                  conversationId: body.conversationId,
                  from: body.senderId,
                  messageIds: have,
                  have: bitsOf,
                ),
              );
            if (read.isNotEmpty) {
              acks.add(
                MeshAck(
                  conversationId: body.conversationId,
                  from: body.senderId,
                  messageIds: read,
                  read: true,
                ),
              );
            }
            // Receipts this phone cannot check yet (the reader's key changed): keep them for after a key sync,
            // or the messages they confirm would wait forever. Ones already applied are harmless to apply again.
            if (unverified > 0) return 'receipt from ${body.senderId} not verifiable with the keys held';
            return null;
          }
          // Typing went in mailbox items before spec §5.21's beacon tags: ignore any still on the air.
          if (body.kind == 'typing') return null;
          if (!signedOk && !k.verifySender(body)) {
            return 'sender ${body.senderId} not verifiable with the keys held';
          }
          messages.add(
            ChatMessage(
              id: body.id,
              conversationId: body.conversationId,
              senderId: body.senderId,
              // An older app sent no name: the one known from the shared group.
              senderName: body.senderName ?? k.nameOf(body.senderId),
              kind: ChatKind.values.asNameMap()[body.kind] ?? ChatKind.text,
              body: body.body,
              mediaPath: audio.isEmpty ? null : await saveAudio(body.id, audio),
              durationMs: body.durationMs,
              waveform: body.waveform,
              replyTo: body.replyTo,
              origin: ChatOrigin.fromWire(body.origin),
              createdAt: body.createdAt,
              signature: body.sig == null ? null : base64.encode(body.sig!),
              state: body.senderId == k.meId
                  ? DeliveryState.sent
                  : DeliveryState.received,
            ),
          );
        } catch (e) {
          debugPrint('[chat] dropped a bad envelope: $e');
        }
        return null;
      }
    }
    return 'no key held opens it';
  }

  /// A group key sealed to someone: opened and adopted when it is for this user and newer than theirs;
  /// otherwise left alone (this phone's native mailbox already carries it on).
  Future<String?> _openSealed(SealedGroupKey sealed, ChatKeys k) async {
    if (sealed.to != k.meId) return 'not for us';
    if ((k.trust.versions[sealed.groupId] ?? 0) >= sealed.version) return 'not for us'; // already have it
    final authority = k.trust.authority, mine = k.trust.identity;
    if (authority == null || mine == null) return 'group key arrived before the authority key was pinned';
    final opened = await sealed.open(authority: authority, mine: mine);
    if (opened == null) {
      debugPrint('[chat] a sealed group key did not check out; dropped');
      return 'not for us';
    }
    debugPrint('[chat] new key v${opened.version} for group ${sealed.groupId} arrived over Bluetooth');
    await onGroupKey?.call(sealed.groupId, opened.version, opened.key, opened.members);
    return null;
  }
}
