import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../crypto/chat_crypto.dart';
import '../transport/mesh_transport.dart' show MeshAck;
import 'chat_db.dart';
import 'chat_models.dart';
import 'dart:io';
import '../../people/person_safety.dart';

/// The one place screens read chats from and send through.
///
/// Everything lands in the phone's database first, so the UI shows a message the moment it is
/// sent or heard and works offline. An outbox keeps unsent messages until a transport takes them;
/// a message keeps its id from the first try, so the backend stores it once however often it goes.
class ChatRepository {
  ChatRepository({
    required this._db,
    required this._backend,
    required this._sender,
    required this.meId,
    this._hiddenGroups,
    this._recipients,
    this.onHave,
    this.relayUpload,
    this._cancelMesh,
    this._sendReceipts,
    this._queryReceipts,
    this._sendReadNearby,
    int Function()? now,
    String Function()? newId,
  }) : _now = now ?? (() => DateTime.now().millisecondsSinceEpoch),
       _newId = newId ?? (() => const Uuid().v7());

  final ChatDb _db;
  final ChatBackend _backend;
  final ChatSender _sender;
  final String meId;
  final int Function() _now;
  final String Function() _newId;

  /// Group ids the user left/deleted that the server may still list for a moment.
  final Future<Set<String>> Function()? _hiddenGroups;

  /// Ids of the people a message to a conversation must reach (everyone but me).
  final Future<List<String>> Function(String conversationId)? _recipients;

  /// Posts a message that came over Bluetooth to the server for its sender (`/chat/relay`); returns who has it.
  final Future<Set<String>> Function(ChatMessage m, String signature)? relayUpload;

  /// Told when a member is known to have one of this phone's messages (ack, beacon receipt or the server's).
  final Future<void> Function(String messageId, String memberId)? onHave;

  /// Takes items off the Bluetooth mailbox.
  final Future<void> Function(List<String> meshIds)? _cancelMesh;

  /// My "delivered" receipts to the server, and the server's receipts for my messages.
  final Future<void> Function(
    String conversationId,
    List<String> messageIds,
    ReceiptState state,
  )?
  _sendReceipts;
  final Future<List<({String messageId, String memberId, ReceiptState state})>>
  Function(List<String> messageIds)?
  _queryReceipts;

  /// My "read" receipts back over Bluetooth, for messages that came that way; true when they went on the air.
  final Future<bool> Function(
    String conversationId,
    List<({String id, String senderId})> items,
  )?
  _sendReadNearby;

  Future<Set<String>> _hidden() async {
    try {
      return await _hiddenGroups?.call() ?? <String>{};
    } catch (_) {
      return <String>{};
    }
  }

  /// Conversation ids whose data changed.
  final _changes = StreamController<String>.broadcast();
  final _incoming = StreamController<ChatMessage>.broadcast();

  /// Messages from others new to this phone (live, from phones nearby): for notifications.
  Stream<ChatMessage> get incoming => _incoming.stream;
  String? _open;
  Future<void>? _flushing;
  bool _flushAgain = false;
  bool _disposed = false;
  Future<void> _reads = Future.value();
  final _readUpTo = <String, int>{};

  static const _maxBackoff = Duration(minutes: 5);

  /// `next_at` of an outbox row that moves only when the network changes (no timer, no attempt counted).
  static const _never = 1 << 53;

  /// A server error is tried this often (about 1 h 40 min with the backoff below), then the message fails
  /// and the user can tap to retry.
  static const _maxAttempts = 20;

  Timer? _wake;
  Timer? _receiptTimer;
  final _receiptQueue = <String, Set<String>>{};

  void dispose() {
    _disposed = true;
    _wake?.cancel();
    _receiptTimer?.cancel();
    _changes.close();
    _incoming.close();
  }

  // ---------------------------------------------------------------- reading

  Stream<List<ChatConversation>> watchConversations() =>
      _watch(_db.conversations, (_) => true);

  Stream<List<ChatMessage>> watchMessages(String conversationId) =>
      _watch(() => _db.messages(conversationId), (id) => id == conversationId);

  /// Emits now and after every relevant change, in order.
  Stream<T> _watch<T>(
    Future<T> Function() load,
    bool Function(String) relevant,
  ) {
    late final StreamController<T> out;
    StreamSubscription<String>? sub;
    var pending = Future<void>.value();
    void emit() => pending = pending.then((_) async {
      final value = await load();
      if (!out.isClosed) out.add(value);
    });
    out = StreamController<T>(
      onListen: () {
        sub = _changes.stream.where(relevant).listen((_) => emit());
        emit();
      },
      onCancel: () => sub?.cancel(),
    );
    return out.stream;
  }

  /// Ids of conversations whose data changed (messages, receipts, members).
  Stream<String> get changes => _changes.stream;

  void _changed(String conversationId) {
    if (!_disposed) _changes.add(conversationId);
  }

  // ---------------------------------------------------------------- server sync

  Future<void> syncConversations() async {
    // Read with no internet: the server counts unread from what it has been told, so it hears first.
    await tellReadPoints();
    final untold = await _db.readPoints();
    final hidden = await _hidden();
    final list = [
      for (final c in await _backend.conversations())
        if (!hidden.contains(c.groupId ?? c.id)) c,
    ];
    // Read here up to the newest message the server has: nothing unread, whatever its count says.
    bool readHere(ChatConversation c) {
      final upTo = untold[c.id];
      final last = c.lastMessage?.createdAt ?? c.updatedAt;
      return upTo != null && last <= upTo;
    }

    await _db.putConversations([
      for (final c in list)
        c.id == _open || readHere(c)
            ? ChatConversation(
                id: c.id,
                kind: c.kind,
                title: c.title,
                peerId: c.peerId,
                groupId: c.groupId,
                unread: 0,
                updatedAt: c.updatedAt,
              )
            : c,
    ]);
    for (final c in list) {
      final last = c.lastMessage;
      if (last != null) await _store(last);
      _changed(c.id);
    }
    // Direct conversations started with no internet: the server makes them now (same id).
    final known = {for (final c in list) c.id};
    for (final c in await _db.conversations()) {
      final peer = c.peerId;
      if (c.kind != ConversationKind.direct ||
          peer == null ||
          known.contains(c.id))
        continue;
      try {
        await _backend.openDirect(peer);
      } catch (e) {
        debugPrint(
          '[chat] direct conversation ${c.id} not on the server yet: $e',
        );
      }
    }
  }

  /// The newest page from the backend (history, or catching up after being offline).
  Future<void> loadLatest(String conversationId) async {
    try {
      for (final m in await _backend.messages(conversationId)) {
        await _store(m);
      }
    } catch (e) {
      debugPrint('[chat] could not load $conversationId: $e');
      return;
    }
    _changed(conversationId);
    if (_open == conversationId) await _read(conversationId);
  }

  /// A direct conversation with [peerId]: from the server, or with no internet started on this
  /// phone under the same id (the server creates it at the next sync).
  Future<ChatConversation> startDirect(
    String peerId, {
    required String title,
  }) async {
    try {
      return await openDirect(peerId);
    } catch (e) {
      final id = ChatCrypto.directConversationId(meId, peerId);
      final existing = (await _db.conversations())
          .where((c) => c.id == id)
          .firstOrNull;
      if (existing != null) return existing;
      final c = ChatConversation(
        id: id,
        kind: ConversationKind.direct,
        title: title,
        peerId: peerId,
        updatedAt: _now(),
      );
      await _db.putConversation(c);
      _changed(id);
      return c;
    }
  }

  Future<ChatConversation> openDirect(String peerId) async {
    final c = await _backend.openDirect(peerId);
    await _db.putConversation(c);
    _changed(c.id);
    return c;
  }

  /// A conversation and everything of it on this phone (messages, outbox, voice notes).
  Future<void> purgeConversation(String id) async {
    final files = await _db.mediaPaths(id);
    await _db.deleteConversation(id);
    if (_open == id) _open = null;
    _readUpTo.remove(id);
    for (final path in files) {
      try {
        final f = File(path);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
    _changed(id);
  }

  /// Group conversations whose group is not in [liveGroupIds] (left, removed, deleted).
  Future<void> pruneGroupConversations(Set<String> liveGroupIds) async {
    for (final c in await _db.conversations()) {
      if (c.kind != ConversationKind.group) continue;
      if (!liveGroupIds.contains(c.groupId ?? c.id))
        await purgeConversation(c.id);
    }
  }

  // ---------------------------------------------------------------- incoming

  /// A message heard live (the backend's stream, or phones nearby).
  Future<bool> receive(ChatMessage m) async {
    if ((await _hidden()).contains(m.conversationId)) return false;
    await PersonSafety.instance.ensureLoaded();
    if (m.senderId != meId && PersonSafety.instance.isBlocked(m.senderId))
      return false;
    final isNew = await _store(m);
    // A note (Saarthi could not answer) is shown, but is not a message to read or be told about.
    final fromOthers = isNew && m.senderId != meId && m.kind != ChatKind.system;
    if (fromOthers && !_disposed) _incoming.add(m);
    if (fromOthers) {
      if (_open == m.conversationId) {
        await _read(m.conversationId);
      } else {
        await _db.addUnread(m.conversationId, 1);
      }
    }
    _changed(m.conversationId);
    return isNew;
  }

  /// Stores a message from elsewhere; true when it was new to this phone.
  Future<bool> _store(ChatMessage m) async {
    final local = await _db.message(m.id);
    if (local != null) {
      final mine = local.senderId == meId;
      await _db.putMessage(
        m.copyWith(
          senderName: m.senderName ?? local.senderName,
          mediaId: m.mediaId ?? local.mediaId,
          mediaPath: m.mediaPath ?? local.mediaPath,
          durationMs: m.durationMs ?? local.durationMs,
          // The server copy must not downgrade a message every recipient already acknowledged or read.
          state: !mine
              ? DeliveryState.received
              : (local.state == DeliveryState.delivered ||
                        local.state == DeliveryState.read
                    ? local.state
                    : DeliveryState.sent),
        ),
      );
      if (mine) await _db.dequeue(m.id);
      return false;
    }
    if (!await _db.hasConversation(m.conversationId)) {
      try {
        await syncConversations();
      } catch (_) {}
      // Offline, a first direct message: the conversation is made here, under the sender's name, so the list
      // and the notification name the person instead of "Someone".
      if (!await _db.hasConversation(m.conversationId) &&
          m.senderId != meId &&
          m.conversationId == ChatCrypto.directConversationId(meId, m.senderId)) {
        await startDirect(m.senderId, title: m.senderName ?? 'Someone');
      }
    }
    await _db.putMessage(
      m.senderId == meId ? m.copyWith(state: DeliveryState.sent) : m,
    );
    await _db.touch(m.conversationId, m.createdAt);
    if (m.senderId != meId && m.kind != ChatKind.system)
      _queueReceipt(m); // every path (live, nearby, history)
    return true;
  }

  // ---------------------------------------------------------------- read state

  /// The conversation now on screen (null when none): its messages count as read.
  void opened(String? conversationId) {
    _open = conversationId;
    if (conversationId != null) unawaited(_read(conversationId));
  }

  /// Everything in [conversationId] read, without it being open on screen.
  Future<void> markRead(String conversationId) => _read(conversationId);

  Future<void> _read(String conversationId) => _reads = _reads.then((_) async {
    await _db.clearUnread(conversationId);
    _changed(conversationId);
    await _db.markAllRead(conversationId, meId: meId);
    await _sendReads(conversationId);
    final latest = (await _db.messages(conversationId, limit: 1)).lastOrNull;
    if (latest == null || (_readUpTo[conversationId] ?? 0) >= latest.createdAt)
      return;
    // Kept on the phone until the server has it, so reading with no internet still counts.
    await _db.readPoint(conversationId, latest.createdAt);
    await _tellReadPoint(conversationId, latest.createdAt);
  });

  /// Tells the server how far the user has read; false when it could not be reached (told later).
  Future<bool> _tellReadPoint(String conversationId, int upTo) async {
    try {
      await _backend.markRead(conversationId, upTo);
    } catch (_) {
      return false;
    }
    _readUpTo[conversationId] = max(_readUpTo[conversationId] ?? 0, upTo);
    await _db.readPointTold(conversationId, upTo);
    return true;
  }

  /// Read points from a time with no internet go to the server (before it is asked for unread counts).
  Future<void> tellReadPoints() async {
    for (final e in (await _db.readPoints()).entries) {
      if (!await _tellReadPoint(e.key, e.value)) return;
    }
  }

  /// My "read" receipts (spec §5.20): to the server, which tells the senders; and, for messages that came over
  /// Bluetooth, back over Bluetooth too, so a sender with no internet turns blue. Each goes once; what could
  /// not go now goes later ([retryNow], the next open).
  Future<void> _sendReads(String conversationId) async {
    await _sendReadsOnline(conversationId: conversationId);
    final nearby = _sendReadNearby;
    if (nearby == null) return;
    final owed = await _db.readsOwedNearby(conversationId);
    if (owed.isEmpty) return;
    try {
      if (await nearby(conversationId, owed))
        await _db.readsSent(owed.map((r) => r.id), online: false);
    } catch (e) {
      debugPrint('[chat] read receipts not put on the air: $e');
    }
  }

  Future<void> _sendReadsOnline({String? conversationId}) async {
    final send = _sendReceipts;
    if (send == null) return;
    final owed = await _db.readsOwedOnline(conversationId: conversationId);
    final byConversation = <String, List<String>>{};
    for (final r in owed) {
      (byConversation[r.conversationId] ??= []).add(r.id);
    }
    for (final e in byConversation.entries) {
      for (var i = 0; i < e.value.length; i += 100) {
        final ids = e.value.sublist(i, min(i + 100, e.value.length));
        try {
          await send(e.key, ids, ReceiptState.read);
          await _db.readsSent(ids, online: true);
        } catch (_) {
          return; // offline: retryNow() sends them when the network is back
        }
      }
    }
  }

  // ---------------------------------------------------------------- sending

  Future<ChatMessage> send(ChatDraft draft) async {
    final body = draft.body?.trim();
    if (draft.kind == ChatKind.text && (body == null || body.isEmpty)) {
      throw ArgumentError('Nothing to send');
    }
    final m = ChatMessage(
      id: _newId(),
      conversationId: draft.conversationId,
      senderId: meId,
      kind: draft.kind,
      body: body,
      mediaPath: draft.mediaPath,
      durationMs: draft.durationMs,
      waveform: draft.waveform,
      replyTo: draft.replyTo,
      origin: ChatOrigin.online,
      createdAt: _now(),
      state: DeliveryState.sending,
    );
    await _db.putMessage(m);
    await _snapshotTargets(m);
    await _db.enqueue(m.id);
    await _db.touch(m.conversationId, m.createdAt);
    _changed(m.conversationId);
    unawaited(flush());
    return m;
  }

  /// Puts a message made on this phone for others (a Saarthi answer made offline) on the outbox.
  /// A voice note's audio is now on this phone at [path].
  Future<void> rememberMedia(String messageId, String path) async {
    final m = await _db.message(messageId);
    if (m == null) return;
    await _db.setMediaPath(messageId, path);
    _changed(m.conversationId);
  }

  /// The latest messages of a conversation, oldest first (context for `@saarthi`).
  Future<List<ChatMessage>> recent(String conversationId, {int limit = 10}) =>
      _db.messages(conversationId, limit: limit);

  /// Written messages on this phone containing [query], newest first.
  Future<List<ChatMessage>> search(String query, {int limit = 30}) =>
      _db.search(query, limit: limit);

  Future<void> sendPrepared(ChatMessage m) async {
    await _db.putMessage(m.copyWith(state: DeliveryState.sending));
    await _snapshotTargets(m);
    await _db.enqueue(m.id);
    await _db.touch(m.conversationId, m.createdAt);
    _changed(m.conversationId);
    unawaited(flush());
  }

  /// Tries every message that is due. Safe to call often; runs one pass at a time.
  /// Keeps the sender's signature of a message received over Bluetooth, so this phone can post it once online.
  Future<void> rememberRelay(ChatMessage m) async {
    final sig = m.signature;
    if (sig != null && m.kind == ChatKind.text && m.senderId != meId) await _db.addRelayUpload(m.id, sig);
  }

  /// Posts what came over Bluetooth, once each. Stops at the first network failure (the next pass retries);
  /// a refusal (the server does not accept this message) is final.
  Future<int> uploadRelays() async {
    final post = relayUpload;
    if (post == null) return 0;
    var n = 0;
    for (final (m, sig) in await _db.pendingRelayUploads()) {
      try {
        final have = await post(m, sig);
        await _db.markRelayUploaded(m.id);
        n++;
        for (final member in have) {
          await onHave?.call(m.id, member);
        }
      } on RelayRefused catch (e) {
        debugPrint('[chat] ${m.id} not accepted for relay: $e');
        await _db.markRelayUploaded(m.id);
      } catch (e) {
        debugPrint('[chat] relay upload will retry: $e');
        break;
      }
    }
    return n;
  }

  Future<void> flush() {
    final running = _flushing;
    if (running != null) {
      _flushAgain = true;
      return running;
    }
    return _flushing = _flushPasses().whenComplete(() => _flushing = null);
  }

  /// A way out just opened (back online, keys arrived): try everything now, and tell the server what we got.
  /// The other person's keys changed: what this user still has on the air to them was sealed for the old key and
  /// can never be opened. Take it off and send it again, sealed for the new one.
  Future<void> resealConversation(String conversationId) async {
    final onAir = await _db.meshItemsIn(conversationId, meId);
    if (onAir.isEmpty) return;
    try {
      await _cancelMesh?.call(onAir.values.toList());
    } catch (e) {
      debugPrint('[chat] old copies not taken off the air: $e');
    }
    for (final id in onAir.keys) {
      await _db.clearMeshItem(id);
      await _db.enqueue(id);
    }
    debugPrint('[chat] ${onAir.length} message(s) re-sealed for a changed key');
    await flush();
  }

  Future<void> retryNow() async {
    for (final item in await _db.due(1 << 62)) {
      await _db.retryAt(item.id, item.attempts, 0);
    }
    unawaited(_flushReceipts());
    unawaited(_sendReadsOnline());
    await flush();
  }

  Future<void> _flushPasses() async {
    do {
      _flushAgain = false;
      for (final item in await _db.due(_now())) {
        if (_disposed) return;
        final m = await _db.message(item.id);
        if (m == null) {
          await _db.dequeue(item.id);
          continue;
        }
        SendOutcome outcome;
        try {
          outcome = await _sender.send(m);
        } catch (e) {
          debugPrint('[chat] send ${m.id} failed: $e');
          outcome = SendOutcome.retryLater;
        }
        switch (outcome) {
          case SendOutcome.sent:
            await _db.dequeue(m.id);
            await _db.setStateIf(
              m.id,
              DeliveryState.sent,
              from: {
                DeliveryState.sending,
                DeliveryState.nearby,
                DeliveryState.waiting,
              },
            );
          case SendOutcome.refused:
            await _db.dequeue(m.id);
            await _db.setState(m.id, DeliveryState.failed);
          case SendOutcome.retryLater || SendOutcome.offline:
            final attempts = item.attempts + 1;
            if (attempts >= _maxAttempts) {
              await _db.dequeue(m.id);
              await _db.setState(m.id, DeliveryState.failed);
            } else {
              await _db.retryAt(
                m.id,
                attempts,
                _now() + _backoff(attempts).inMilliseconds,
              );
            }
          case SendOutcome.waitForNetwork:
            await _db.setStateIf(
              m.id,
              DeliveryState.waiting,
              from: {DeliveryState.sending},
            );
            await _db.retryAt(m.id, item.attempts, _never);
          case SendOutcome.queuedNearby:
            await _db.putMessage(
              m.copyWith(state: DeliveryState.nearby, origin: ChatOrigin.mesh),
            );
            await _db.retryAt(
              m.id,
              0,
              _never,
            ); // the mailbox retransmits by itself; only the internet moves it on
        }
        _changed(m.conversationId);
      }
    } while (_flushAgain && !_disposed);
    unawaited(_scheduleWake());
  }

  /// The retry timer that was missing: wakes at the earliest due `next_at` of rows that can be tried.
  Future<void> _scheduleWake() async {
    _wake?.cancel();
    if (_disposed) return;
    final next = await _db.nextAttemptAt(_never);
    if (next == null) return;
    final wait = max(next - _now(), 500);
    _wake = Timer(Duration(milliseconds: wait), () => unawaited(flush()));
  }

  // ---------------------------------------------------------------- delivery receipts

  /// Who must receive a message of mine, fixed when it is sent (members who join later are not owed it).
  Future<void> _snapshotTargets(ChatMessage m) async {
    final who = _recipients;
    if (who == null) return;
    try {
      await _db.putTargets(m.id, await who(m.conversationId));
    } catch (e) {
      debugPrint('[chat] recipients of ${m.id} unknown: $e');
    }
  }

  /// Which native mailbox item carries [messageId].
  Future<void> rememberMesh(String messageId, String meshId) =>
      _db.setMeshItem(messageId, meshId);

  /// [memberId] has [messageId] (a Bluetooth ack, or the server's receipt). When every recipient has it, the
  /// message is `delivered` and its mailbox item is taken off the air: the mesh stops, like a TCP sender
  /// that has seen the last ACK. The upload to the server (outbox) is separate and continues.
  Future<void> noteReceipt(
    String messageId,
    String memberId,
    ReceiptState state,
  ) async {
    final m = await _db.message(messageId);
    if (m == null || m.senderId != meId) return;
    final changed = await _db.markReceipt(
      messageId,
      memberId,
      state.name,
      _now(),
    );
    if (!changed) return;
    if (onHave != null) {
      try {
        await onHave!(messageId, memberId);
      } catch (e) {
        debugPrint('[chat] relay tracker not told: $e');
      }
    }
    if ((await _db.pendingTargets(messageId)).isEmpty &&
        await _db.hasTargets(messageId)) {
      final mesh = await _db.meshItem(messageId);
      if (mesh != null) {
        try {
          await _cancelMesh?.call([mesh]);
          await _db.clearMeshItem(messageId);
        } catch (e) {
          debugPrint('[chat] mailbox item not cancelled: $e');
        }
      }
      await _db.setStateIf(
        messageId,
        DeliveryState.delivered,
        from: {
          DeliveryState.sending,
          DeliveryState.waiting,
          DeliveryState.nearby,
          DeliveryState.sent,
        },
      );
      if (await _db.everyoneRead(messageId)) {
        await _db.setStateIf(
          messageId,
          DeliveryState.read,
          from: {
            DeliveryState.sending,
            DeliveryState.waiting,
            DeliveryState.nearby,
            DeliveryState.sent,
            DeliveryState.delivered,
          },
        );
      }
    }
    _changed(m.conversationId);
  }

  /// Bluetooth acknowledgements that arrived ("has it", or "has read it").
  Future<void> receiveAcks(List<MeshAck> acks) async {
    for (final a in acks) {
      for (final id in a.messageIds) {
        await noteReceipt(
          id,
          a.from,
          a.read ? ReceiptState.read : ReceiptState.delivered,
        );
      }
    }
  }

  /// For receipt tags heard in beacons (spec §5.22): my messages still waiting on someone, a conversation's
  /// newest messages, and the newest message from someone else.
  Future<
    List<
      ({
        String messageId,
        String conversationId,
        int createdAt,
        String memberId,
        String state,
      })
    >
  >
  awaitingReceipts() => _db.awaitingReceipts();

  Future<List<({String id, String senderId, int createdAt})>> recentIds(
    String conversationId,
  ) => _db.recentIds(conversationId);

  Future<String?> newestFromOthers(String conversationId) =>
      _db.newestFromOthers(conversationId, meId);

  /// The conversation on screen, if any.
  String? get openConversation => _open;

  /// Back online: ask the server which of my messages have been delivered meanwhile.
  Future<void> syncReceipts() async {
    final query = _queryReceipts;
    if (query == null) return;
    try {
      final ids = await _db.messagesAwaitingReceipts();
      if (ids.isEmpty) return;
      for (final r in await query(ids)) {
        await noteReceipt(r.messageId, r.memberId, r.state);
      }
    } catch (e) {
      debugPrint('[chat] receipts not synced: $e');
    }
  }

  /// My own "delivered" receipts for messages I received, batched (2 s) and kept until the server takes them.
  void _queueReceipt(ChatMessage m) {
    if (_sendReceipts == null) return;
    (_receiptQueue[m.conversationId] ??= {}).add(m.id);
    _receiptTimer ??= Timer(const Duration(seconds: 2), () {
      _receiptTimer = null;
      unawaited(_flushReceipts());
    });
  }

  Future<void> _flushReceipts() async {
    final send = _sendReceipts;
    if (send == null) return;
    for (final cid in _receiptQueue.keys.toList()) {
      final all = (_receiptQueue[cid] ?? {}).toList();
      for (var i = 0; i < all.length; i += 100) {
        final ids = all.sublist(i, min(i + 100, all.length));
        try {
          await send(cid, ids, ReceiptState.delivered);
          _receiptQueue[cid]?.removeAll(ids);
        } catch (_) {
          return; // offline: retryNow() sends them when the network is back
        }
      }
      if (_receiptQueue[cid]?.isEmpty ?? false) _receiptQueue.remove(cid);
    }
  }

  static Duration _backoff(int attempts) {
    final seconds = 5 * pow(2, min(attempts - 1, 10));
    return Duration(seconds: min(seconds.toInt(), _maxBackoff.inSeconds));
  }

  /// A failed message, tried again from the start.
  Future<void> retry(String messageId) async {
    final m = await _db.message(messageId);
    if (m == null || m.senderId != meId) return;
    await _db.setState(messageId, DeliveryState.sending);
    await _db.enqueue(messageId);
    await _db.retryAt(messageId, 0, 0);
    _changed(m.conversationId);
    unawaited(flush());
  }
}
