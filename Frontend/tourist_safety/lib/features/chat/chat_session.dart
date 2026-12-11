import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/net/connectivity_service.dart';
import 'mentions.dart' show ChatPerson;
import 'crypto/chat_crypto.dart';
import 'crypto/chat_keys.dart';
import 'data/chat_models.dart';
import 'data/chat_repository.dart';
import 'saarthi/local_responder.dart';
import 'saarthi/mention.dart';
import 'transport/chat_transport_selector.dart';
import 'transport/mesh_transport.dart' show MeshInbound, MeshTyping;
import 'typing.dart';
import 'ui/chat_view.dart';

/// One signed-in user's chat: brings live messages, messages from phones nearby, reconnects and
/// key changes into the repository. Lives from sign-in to sign-out.
class ChatSession implements ChatView {
  ChatSession({
    required this.repo,
    required this._live,
    required this._resync,
    required this._net,
    required this._nearbyArrived,
    required this._receiveNearby,
    required this._sendAck,
    required this._setListening,
    required this._setHints,
    this.responder,
    this._routeNow,
    this.onRead,
    this._sendTypingOnline,
    this._sendTypingNearby,
    Stream<Uint8List>? beaconTags,
    this._typingFromTag,
    this._setReceiptNearby,
    this._setOnScreen,
    this.onMeshReceived,
    this.onMeshAck,
    this.onTypingHeard,
    DateTime Function()? now,
    Duration answeringTimeout = const Duration(seconds: 90),
  }) : _now = now ?? DateTime.now,
       _answeringTimeout = answeringTimeout,
       _beaconTags = beaconTags ?? const Stream.empty();

  final ChatRepository repo;

  /// Someone is typing to this phone over Bluetooth: the radio listens at full rate for their message.
  final Future<void> Function()? onTypingHeard;
  DateTime? _typingBoostAt;

  /// A message from someone else arrived over Bluetooth: the relay tracker decides whether to keep carrying it.
  final Future<void> Function(ChatMessage m)? onMeshReceived;

  /// An ack over Bluetooth said who has a message (bits over the conversation's members).
  final Future<void> Function(String conversationId, String messageId, Uint8List bits)? onMeshAck;
  final Stream<Map<String, dynamic>> _live;
  final Stream<void> _resync;
  final Stream<NetState> _net;
  final Stream<void> _nearbyArrived;
  final Future<MeshInbound> Function() _receiveNearby;

  /// Acknowledges messages received over Bluetooth (one envelope per batch).
  final Future<void> Function(
    String conversationId,
    List<({String id, String senderId})> items,
  )
  _sendAck;

  /// Keeps the Bluetooth radio listening while this phone is offline (a mesh-only service).
  final Future<void> Function(bool active) _setListening;

  final _ackQueue =
      <String, Map<String, String>>{}; // conversation -> message id -> sender
  Timer? _ackTimer;
  Timer? _listenOff;
  bool _listening = false;
  final Future<void> Function(List<Uint8List> hints) _setHints;
  final DateTime Function() _now;
  final ChatRoute Function()? _routeNow;

  /// "Saarthi is writing" with no news for this long is dropped (the backend gives up after 60 s;
  /// a done event can be lost while the stream reconnects).
  final Duration _answeringTimeout;
  final _answeringExpiry = <String, Timer>{};

  /// Answers `@saarthi` on this phone when there is no internet (null: never).
  final LocalChatResponder? responder;

  /// A conversation came on screen (its notification can go).
  final void Function(String conversationId)? onRead;

  /// "Typing" / "stopped" to the backend's live streams, and in this phone's beacon (spec §5.21).
  final Future<void> Function(String conversationId, bool on)?
  _sendTypingOnline;
  final Future<void> Function(String conversationId, {required bool on})?
  _sendTypingNearby;

  /// Tags heard in chat beacons nearby (spec §5.21, §5.22): typing, or receipts for my messages.
  final Stream<Uint8List> _beaconTags;
  final MeshTyping? Function(List<int> tag)? _typingFromTag;

  /// A delivered/read receipt in this phone's beacon (spec §5.22).
  final Future<void> Function(
    String conversationId,
    String messageId, {
    required bool read,
  })?
  _setReceiptNearby;

  /// What receipt tags heard in beacons would mean: built from my messages still waiting on someone, again
  /// only after chat data changed (a tag that matches nothing then is about someone else's messages), and at
  /// most every [_receiptTableEvery].
  Map<String, _ReceiptHit> _receiptTable = const {};
  bool _receiptTableStale = true;
  DateTime? _receiptTableAt;
  static const _receiptTableEvery = Duration(milliseconds: 500);
  final _receiptsApplied = <String, DateTime>{};
  Future<void> _tagWork = Future.value();

  /// A beacon is heard about once a second while its tag is on: without one for this long, they stopped.
  static const beaconTypingTtl = Duration(seconds: 3);

  final _typing = TypingTracker();
  late final _typingOut = TypingThrottle(_signalTyping);

  /// Tells the radio a chat screen is showing (spec §5.22); [onScreen] counts the screens.
  final Future<void> Function(bool visible)? _setOnScreen;
  final _screens = <Object>{};

  final _subs = <StreamSubscription<Object?>>[];
  final _answering = <String>{};
  final _answeringOut = StreamController<Set<String>>.broadcast();
  final _routesOut = StreamController<ChatRoute>.broadcast();
  Timer? _hintTimer;
  Future<void> _draining = Future.value();
  ChatRoute? _route;

  ChatKeys keys = ChatKeys.empty;

  @override
  String get meId => repo.meId;

  @override
  Stream<Set<String>> get aiAnswering => _answeringOut.stream;

  @override
  Set<String> get answeringNow => Set.unmodifiable(_answering);

  @override
  ChatRoute get route => _routeNow?.call() ?? _route ?? ChatRoute.internet;

  @override
  Typists get typingNow => _typing.now;

  @override
  Stream<Typists> get typingChanges => _typing.changes;

  @override
  void typing(String conversationId, {required bool on}) => on
      ? _typingOut.keystroke(conversationId)
      : _typingOut.stop(conversationId);

  @override
  void onScreen(Object owner, {required bool visible}) {
    final was = _screens.isNotEmpty;
    visible ? _screens.add(owner) : _screens.remove(owner);
    if (_screens.isNotEmpty == was) return;
    unawaited(
      _setOnScreen?.call(_screens.isNotEmpty).catchError((Object e) {
        debugPrint('[chat] radio not told about the screen: $e');
      }),
    );
  }

  /// One typing signal, by the way messages go right now.
  Future<void> _signalTyping(String conversationId, bool on) async {
    try {
      if (route == ChatRoute.internet) {
        await _sendTypingOnline?.call(conversationId, on);
      } else {
        await _sendTypingNearby?.call(conversationId, on: on);
      }
    } catch (e) {
      debugPrint('[chat] typing not sent: $e');
    }
  }

  @override
  Stream<ChatRoute> get routes => _routesOut.stream;

  @override
  Stream<List<ChatConversation>> watchConversations() =>
      repo.watchConversations();

  @override
  Stream<List<ChatMessage>> watchMessages(String conversationId) =>
      repo.watchMessages(conversationId);

  @override
  Future<void> retry(String messageId) => repo.retry(messageId);

  /// Marks [conversationId] read (a reply from its notification) without opening it on screen.
  Future<void> markRead(String conversationId) {
    onRead?.call(conversationId);
    return repo.markRead(conversationId);
  }

  @override
  void opened(String? conversationId) {
    repo.opened(conversationId);
    if (conversationId != null) onRead?.call(conversationId);
  }

  @override
  Future<void> refresh() => _catchUp();

  @override
  Future<void> loadLatest(String conversationId) =>
      repo.loadLatest(conversationId);

  @override
  Future<ChatConversation> directWith(String peerId, {required String name}) =>
      repo.startDirect(peerId, title: name);

  @override
  Future<List<ChatMessage>> searchMessages(String query) => repo.search(query);

  @override
  Future<List<ChatPerson>> members(String conversationId) async {
    List<ChatPerson> others(String groupId) => [
      for (final p in keys.membersOf(groupId))
        if (p.id != meId) p,
    ];
    if (keys.isGroup(conversationId)) return others(conversationId);
    final c = (await repo.watchConversations().first)
        .where((c) => c.id == conversationId)
        .firstOrNull;
    final peer = c?.peerId;
    if (c == null) return const [];
    if (c.kind == ConversationKind.direct && peer != null)
      return [ChatPerson(id: peer, name: keys.nameOf(peer) ?? c.title)];
    final group = c.groupId;
    return group == null ? const [] : others(group);
  }

  Future<void> start() async {
    _subs
      // A message from someone ends their "typing" at once.
      ..add(
        repo.incoming.listen(
          (m) => _typing.stopped(m.conversationId, m.senderId),
        ),
      )
      ..add(_live.listen(_onLive))
      ..add(_resync.listen((_) => unawaited(_catchUp())))
      ..add(_nearbyArrived.listen((_) => unawaited(drainNearby())))
      ..add(_beaconTags.listen(_onBeaconTag))
      ..add(repo.changes.listen((_) => _receiptTableStale = true))
      ..add(_net.listen(_onNet));
    unawaited(_applyListening());
    await drainNearby(); // fetched while the app was closed
    await _catchUp();
  }

  Future<void> _catchUp() async {
    try {
      await repo.syncConversations();
    } catch (e) {
      debugPrint('[chat] conversations not synced: $e');
    }
    await repo.retryNow();
    await repo
        .syncReceipts(); // which of my messages were delivered while I was away
  }

  void _onNet(NetState s) {
    final route = ChatTransportSelector.select(s);
    final back = route == ChatRoute.internet && _route != ChatRoute.internet;
    if (route != _route && !_routesOut.isClosed) _routesOut.add(route);
    _route = route;
    unawaited(_applyListening());
    if (back) {
      unawaited(_catchUp());
      unawaited(repo.uploadRelays().catchError((Object _) => 0));
    }
  }

  /// Offline and in conversations: keep the radio on (on at once, off only after 30 s of internet so a
  /// flapping signal does not start and stop the service). Android 12+ only lets this start while the app is
  /// visible; if it is refused the messages simply wait for the internet.
  Future<void> _applyListening() async {
    final want = route == ChatRoute.mesh && !identical(keys, ChatKeys.empty);
    if (want) {
      _listenOff?.cancel();
      _listenOff = null;
      await _radio(true);
    } else if (_listening) {
      _listenOff ??= Timer(const Duration(seconds: 30), () {
        _listenOff = null;
        unawaited(_radio(false));
      });
    }
  }

  /// The app came back to the foreground: listen again if offline (the notification's "Turn off" may have paused
  /// the radio while the app was away).
  void resumed() {
    if (_listening) {
      unawaited(_setListening(true).catchError((Object e) => debugPrint('[chat] radio not switched: $e')));
    } else {
      unawaited(_applyListening());
    }
  }

  Future<void> _radio(bool on) async {
    if (on == _listening) return;
    _listening = on;
    try {
      await _setListening(on);
    } catch (e) {
      _listening = !on;
      debugPrint('[chat] radio not switched: $e');
    }
  }

  void _onLive(Map<String, dynamic> e) {
    final data = (e['data'] as Map?)?.cast<String, dynamic>();
    if (data == null) return;
    switch (e['event']) {
      case 'chat_message':
        try {
          final m = ChatMessage.fromServer(data, meId: repo.meId);
          if (m.kind == ChatKind.ai) _answeringIs(m.conversationId, false);
          unawaited(repo.receive(m));
        } catch (err) {
          debugPrint('[chat] bad live message: $err');
        }
      case 'chat_ai_status':
        final cid = data['conversation_id'] as String?;
        if (cid == null) return;
        _answeringIs(cid, data['status'] == 'pending');
      case 'chat_typing':
        final cid = data['conversation_id'] as String?;
        final who = data['member_id']?.toString();
        if (cid == null || who == null || who == meId) return;
        if (data['state'] == 'stopped') {
          _typing.stopped(cid, who);
        } else {
          _typing.heard(cid, who, name: data['name'] as String?);
        }
      case 'chat_receipt':
        final mid = data['message_id'] as String?;
        final who = data['member_id']?.toString();
        if (mid != null && who != null) {
          unawaited(
            repo.noteReceipt(
              mid,
              who,
              data['state'] == 'read'
                  ? ReceiptState.read
                  : ReceiptState.delivered,
            ),
          );
        }
    }
  }

  /// Sends a message; `@saarthi` with no internet is answered by this phone's model.
  @override
  Future<ChatMessage> send(ChatDraft draft) async {
    final m = await repo.send(draft);
    if (responder != null &&
        m.kind == ChatKind.text &&
        route == ChatRoute.mesh &&
        mentionsSaarthi(m.body)) {
      unawaited(_answerHere(m, photos: draft.photos));
    }
    return m;
  }

  void _answeringIs(String cid, bool on) {
    _answeringExpiry.remove(cid)?.cancel();
    if (on)
      _answeringExpiry[cid] = Timer(
        _answeringTimeout,
        () => _answeringIs(cid, false),
      );
    final changed = on ? _answering.add(cid) : _answering.remove(cid);
    if (changed && !_answeringOut.isClosed)
      _answeringOut.add(Set.of(_answering));
  }

  Future<void> _answerHere(ChatMessage trigger, {List<Uint8List> photos = const []}) async {
    final cid = trigger.conversationId;
    _answeringIs(cid, true);
    try {
      final reply = await responder!.respond(trigger, await repo.recent(cid), photos: photos);
      if (reply.kind == ChatKind.ai) {
        await repo.sendPrepared(reply);
      } else {
        await repo.receive(reply);
      }
    } catch (e) {
      debugPrint('[chat] offline answer not posted: $e');
    } finally {
      _answeringIs(cid, false);
    }
  }

  /// Opens and stores what phones nearby delivered (one pass at a time). Without keys nothing is
  /// taken: the envelopes wait on the native side until they can be opened.
  Future<void> drainNearby() => _draining = _draining.then((_) async {
    if (identical(keys, ChatKeys.empty)) return;
    try {
      final inbound = await _receiveNearby();
      ChatMessage? newest;
      for (final m in inbound.messages) {
        final isNew = await repo.receive(m);
        // Acknowledged even when it is not new (it came over the internet first): otherwise the sender's phone
        // keeps it on the air, and "sending 1 message" in its notification never clears (device run 2026-12-10).
        if (!isNew && m.senderId != meId && m.kind != ChatKind.system) _ackLater(m);
        if (isNew && m.senderId != meId && m.kind != ChatKind.system) {
          _ackLater(m);
          unawaited(repo.rememberRelay(m).then((_) => _route == ChatRoute.internet ? repo.uploadRelays() : 0).catchError((Object _) => 0));
          if (onMeshReceived != null) {
            unawaited(onMeshReceived!(m).catchError((Object e) => debugPrint('[chat] relay not told: $e')));
          }
          if (m.conversationId != repo.openConversation &&
              (newest == null || m.createdAt > newest.createdAt))
            newest = m;
        }
      }
      // "Delivered" at once in the beacon (spec §5.22); a chat on screen says "read" instead (readNearby).
      if (newest != null) {
        unawaited(
          _setReceiptNearby
              ?.call(newest.conversationId, newest.id, read: false)
              .catchError((Object _) {}),
        );
      }
      if (inbound.acks.isNotEmpty) await repo.receiveAcks(inbound.acks);
      for (final a in inbound.acks) {
        for (final e in a.have.entries) {
          await onMeshAck?.call(a.conversationId, e.key, e.value);
        }
      }
    } catch (e) {
      debugPrint('[chat] nearby messages not read: $e');
    }
  });

  /// The user read [conversationId] with messages that came over Bluetooth: "read up to" its newest message
  /// from someone else goes in the beacon (spec §5.22), ahead of the mailbox ack.
  Future<void> readNearby(String conversationId) async {
    final setReceipt = _setReceiptNearby;
    if (setReceipt == null) return;
    try {
      final id = await repo.newestFromOthers(conversationId);
      if (id != null) await setReceipt(conversationId, id, read: true);
    } catch (e) {
      debugPrint('[chat] read receipt not put on the air: $e');
    }
  }

  void _onBeaconTag(Uint8List tag) {
    final typing = _typingFromTag?.call(tag);
    if (typing != null) {
      // At most every 5 s: the beacon repeats the tag about once a second while they type.
      final now = _now();
      if (typing.on && (_typingBoostAt == null || now.difference(_typingBoostAt!) > const Duration(seconds: 5))) {
        _typingBoostAt = now;
        unawaited(onTypingHeard?.call().catchError((Object _) {}));
      }
      typing.on
          ? _typing.heard(
              typing.conversationId,
              typing.from,
              name: typing.name,
              ttl: beaconTypingTtl,
            )
          : _typing.stopped(typing.conversationId, typing.from);
      return;
    }
    _tagWork = _tagWork.then((_) => _receiptTag(tag)).catchError((Object e) {
      debugPrint('[chat] receipt tag not applied: $e');
    });
  }

  /// A receipt tag for one of my messages: "got" marks it delivered to that member, "read" marks my messages
  /// in that conversation up to the named one read by them. Other phones' tags and item ids come through
  /// here too; they match nothing and cost a map lookup.
  Future<void> _receiptTag(Uint8List tag) async {
    final key = _hexTag(tag);
    final now = _now();
    final applied = _receiptsApplied[key];
    if (applied != null &&
        now.difference(applied) < const Duration(seconds: 15))
      return; // heard again while it stays on the air
    var hit = _receiptTable[key];
    if (hit == null) {
      if (!_receiptTableStale) return;
      final at = _receiptTableAt;
      if (at != null && now.difference(at) < _receiptTableEvery) return;
      await _buildReceiptTable(now);
      hit = _receiptTable[key];
      if (hit == null) return;
    }
    _receiptsApplied[key] = now;
    if (_receiptsApplied.length > 64) {
      _receiptsApplied.removeWhere(
        (_, t) => now.difference(t) > const Duration(seconds: 15),
      );
    }
    final id = hit.messageId;
    if (id != null) {
      await repo.noteReceipt(id, hit.member, ReceiptState.delivered);
    } else {
      for (final a in await repo.awaitingReceipts()) {
        // "Read up to" covers what that person has: the message it names, and older ones already delivered
        // to them. An older message still on its way (never delivered) is not read, and stays on the air.
        if (a.conversationId == hit.conversationId &&
            a.memberId == hit.member &&
            a.createdAt <= hit.upTo! &&
            (a.messageId == hit.readId || a.state == 'delivered')) {
          await repo.noteReceipt(a.messageId, hit.member, ReceiptState.read);
        }
      }
    }
  }

  Future<void> _buildReceiptTable(DateTime now) async {
    _receiptTableAt = now;
    _receiptTableStale =
        false; // a change while this builds marks it stale again
    final k = keys;
    final waiting =
        <String, List<({String messageId, String memberId, String state})>>{};
    for (final a in await repo.awaitingReceipts()) {
      (waiting[a.conversationId] ??= []).add((
        messageId: a.messageId,
        memberId: a.memberId,
        state: a.state,
      ));
    }
    final table = <String, _ReceiptHit>{};
    for (final e in waiting.entries) {
      final cid = e.key;
      final key = k.hintKeyFor(cid);
      if (key == null) continue;
      final members = {for (final a in e.value) a.memberId};
      for (final a in e.value) {
        if (a.state != 'pending') continue;
        table[_hexTag(
          ChatCrypto.receiptTag(key, cid, a.memberId, a.messageId, read: false),
        )] = (
          conversationId: cid,
          member: a.memberId,
          messageId: a.messageId,
          upTo: null,
          readId: null,
        );
      }
      for (final x in await repo.recentIds(cid)) {
        for (final member in members) {
          if (x.senderId == member) continue;
          table[_hexTag(
            ChatCrypto.receiptTag(key, cid, member, x.id, read: true),
          )] = (
            conversationId: cid,
            member: member,
            messageId: null,
            upTo: x.createdAt,
            readId: x.id,
          );
        }
      }
    }
    _receiptTable = table;
  }

  static String _hexTag(List<int> b) =>
      b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

  /// Messages that came over Bluetooth are acknowledged back over Bluetooth, batched for 3 s: one small
  /// envelope per conversation per burst (not one per message), and never an ack of an ack.
  void _ackLater(ChatMessage m) {
    (_ackQueue[m.conversationId] ??= {})[m.id] = m.senderId;
    _ackTimer ??= Timer(const Duration(seconds: 3), () {
      _ackTimer = null;
      unawaited(_flushAcks());
    });
  }

  Future<void> _flushAcks() async {
    final batch = Map.of(_ackQueue);
    _ackQueue.clear();
    for (final e in batch.entries) {
      try {
        await _sendAck(e.key, [
          for (final x in e.value.entries) (id: x.key, senderId: x.value),
        ]);
      } catch (err) {
        debugPrint('[chat] ack not sent: $err');
      }
    }
  }

  /// New keys: the radio listens for these conversations from now on (and again each UTC day).
  Future<void> useKeys(ChatKeys k) async {
    keys = k;
    await _pushHints();
    await drainNearby();
    unawaited(_applyListening());
    unawaited(repo.retryNow()); // messages that waited for a key can go now
  }

  Future<void> _pushHints() async {
    _hintTimer?.cancel();
    final now = _now().toUtc();
    try {
      await _setHints(await keys.hints(now));
    } catch (e) {
      debugPrint('[chat] hints not set: $e');
    }
    final nextDay = DateTime.utc(now.year, now.month, now.day + 1, 0, 1);
    _hintTimer = Timer(nextDay.difference(now), () => unawaited(_pushHints()));
  }

  /// [keepRadio]: Bluetooth listening and the on-screen state stay as they are (a background reply lets go
  /// of chat while the app itself may start it again any moment).
  void dispose({bool keepRadio = false}) {
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    _subs.clear();
    _hintTimer?.cancel();
    _ackTimer?.cancel();
    _listenOff?.cancel();
    if (_listening && !keepRadio) unawaited(_setListening(false));
    for (final t in _answeringExpiry.values) {
      t.cancel();
    }
    _answeringExpiry.clear();
    unawaited(_answeringOut.close());
    unawaited(_routesOut.close());
    _typing.dispose();
    _typingOut.dispose();
    if (_screens.isNotEmpty) {
      _screens.clear();
      unawaited(_setOnScreen?.call(false).catchError((Object _) {}));
    }
    repo.dispose();
  }
}

/// What a receipt tag heard in a beacon says: [member] has [messageId] (delivered), or has read
/// [conversationId] up to [upTo].
typedef _ReceiptHit = ({
  String conversationId,
  String member,
  String? messageId,
  int? upTo,
  String? readId,
});
