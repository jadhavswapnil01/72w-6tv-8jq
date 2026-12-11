/// Chat data as the app stores and shows it (design D4).
library;

import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueNotifier;

enum ConversationKind { group, direct }

enum ChatKind { text, voice, ai, system }

/// How a message travelled: the backend, Bluetooth between phones, or answered by Saarthi on a phone.
enum ChatOrigin {
  online('online'),
  mesh('mesh'),
  localAi('local_ai');

  const ChatOrigin(this.wire);
  final String wire;

  static ChatOrigin fromWire(String? s) =>
      values.firstWhere((o) => o.wire == s, orElse: () => online);
}

/// sending: waiting in the outbox; nearby: offered to phones nearby over Bluetooth (and still waiting
/// for the internet to reach the backend); sent: the backend has it; failed: refused;
/// sending: waiting in the outbox; waiting: cannot go out right now (no internet and not possible over
/// Bluetooth: no key yet, a voice note too big for Bluetooth, radio unavailable) and will go when the
/// internet is back; nearby: on the air for phones nearby (and still waiting for the internet to reach the
/// backend); delivered: every recipient acknowledged it (Bluetooth ack or the server's receipt);
/// sent: the backend has it; failed: refused or gave up; received: someone else's message.
/// Stored by name: new states go at the end. `read`: every recipient has read my message (blue ticks).
enum DeliveryState {
  sending,
  waiting,
  nearby,
  delivered,
  sent,
  failed,
  received,
  read,
}

/// What a recipient reports about a message.
enum ReceiptState { delivered, read }

class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.conversationId,
    required this.senderId,
    this.senderName,
    required this.kind,
    this.body,
    this.mediaId,
    this.mediaPath,
    this.durationMs,
    this.waveform,
    this.replyTo,
    required this.origin,
    required this.createdAt,
    required this.state,
    this.signature,
  });

  /// From the backend's JSON (REST page or the `chat_message` live event).
  factory ChatMessage.fromServer(
    Map<String, dynamic> j, {
    required String meId,
  }) {
    final sender = j['sender_id'] as String;
    return ChatMessage(
      id: j['id'] as String,
      conversationId: j['conversation_id'] as String,
      senderId: sender,
      senderName: j['sender_name'] as String?,
      kind: ChatKind.values.asNameMap()[j['kind']] ?? ChatKind.text,
      body: j['body'] as String?,
      mediaId: j['media_id'] as String?,
      durationMs: (j['duration_ms'] as num?)?.toInt(),
      waveform: j['waveform'] as String?,
      replyTo: j['reply_to'] as String?,
      origin: ChatOrigin.fromWire(j['origin'] as String?),
      createdAt: (j['created_at'] as num).toInt(),
      state: sender == meId ? DeliveryState.sent : DeliveryState.received,
    );
  }

  final String id;
  final String conversationId;
  final String senderId;
  final String? senderName;

  /// A voice note's levels: base64, one byte (0-255) per bar.
  final String? waveform;
  final ChatKind kind;
  final String? body;

  /// The voice note on the backend, and the file on this phone.
  final String? mediaId;
  final String? mediaPath;
  final int? durationMs;
  final String? replyTo;
  final ChatOrigin origin;
  final int createdAt;
  final DeliveryState state;

  /// The sender's signature (base64) of a message that came over Bluetooth: what lets a phone with internet post
  /// it for them (`/chat/relay`). Not stored on the message itself.
  final String? signature;

  bool get fromSaarthi => kind == ChatKind.ai;

  Map<String, dynamic> toServer() => {
    'id': id,
    'kind': kind.name,
    'body': ?body,
    'media_id': ?mediaId,
    'duration_ms': ?durationMs,
    'waveform': ?waveform,
    'reply_to': ?replyTo,
    'created_at': createdAt,
    'origin': origin.wire,
  };

  ChatMessage copyWith({
    String? senderName,
    String? body,
    Object? mediaId = _keep,
    Object? mediaPath = _keep,
    int? durationMs,
    ChatOrigin? origin,
    DeliveryState? state,
  }) => ChatMessage(
    id: id,
    conversationId: conversationId,
    senderId: senderId,
    senderName: senderName ?? this.senderName,
    kind: kind,
    body: body ?? this.body,
    mediaId: identical(mediaId, _keep) ? this.mediaId : mediaId as String?,
    mediaPath: identical(mediaPath, _keep)
        ? this.mediaPath
        : mediaPath as String?,
    durationMs: durationMs ?? this.durationMs,
    waveform: waveform,
    replyTo: replyTo,
    origin: origin ?? this.origin,
    createdAt: createdAt,
    state: state ?? this.state,
    signature: signature,
  );
}

const _keep = Object();

class ChatConversation {
  const ChatConversation({
    required this.id,
    required this.kind,
    required this.title,
    this.peerId,
    this.groupId,
    this.lastMessage,
    this.unread = 0,
    required this.updatedAt,
  });

  factory ChatConversation.fromServer(
    Map<String, dynamic> j, {
    required String meId,
  }) {
    final last = j['last_message'];
    return ChatConversation(
      id: j['id'] as String,
      kind: j['kind'] == 'direct'
          ? ConversationKind.direct
          : ConversationKind.group,
      title: (j['title'] as String?) ?? 'Chat',
      peerId: j['peer_id'] as String?,
      groupId: j['group_id'] as String?,
      lastMessage: last is Map<String, dynamic>
          ? ChatMessage.fromServer(last, meId: meId)
          : null,
      unread: (j['unread'] as num?)?.toInt() ?? 0,
      updatedAt: (j['updated_at'] as num?)?.toInt() ?? 0,
    );
  }

  final String id;
  final ConversationKind kind;
  final String title;
  final String? peerId;
  final String? groupId;
  final ChatMessage? lastMessage;
  final int unread;
  final int updatedAt;

  bool get isDirect => kind == ConversationKind.direct;
}

/// What the user typed or recorded, before it becomes a message.
class ChatDraft {
  const ChatDraft._(
    this.conversationId,
    this.kind, {
    this.body,
    this.mediaPath,
    this.durationMs,
    this.waveform,
    this.replyTo,
    this.photos = const [],
  });

  /// [photos] are for Saarthi answering on this phone (a model that can see): they stay on the phone, only the
  /// question and the answer go to the conversation.
  const ChatDraft.text(String conversationId, String body, {String? replyTo, List<Uint8List> photos = const []})
    : this._(conversationId, ChatKind.text, body: body, replyTo: replyTo, photos: photos);

  const ChatDraft.voice(
    String conversationId,
    String path, {
    required int durationMs,
    String? waveform,
  }) : this._(
         conversationId,
         ChatKind.voice,
         mediaPath: path,
         durationMs: durationMs,
         waveform: waveform,
       );

  final String conversationId;
  final ChatKind kind;
  final String? body;
  final String? mediaPath;
  final int? durationMs;
  final String? waveform;
  final String? replyTo;
  final List<Uint8List> photos;
}

/// What happened to one attempt to send a message.
/// Why a message waits for the internet instead of going out over Bluetooth.
enum WaitReason {
  /// No conversation key yet (the group's or the contact's key has not arrived).
  noKey,

  /// Bluetooth is off on this phone.
  bluetoothOff,

  /// Saarthi may not run in the background right now (protection or Nearby permission is missing).
  needsAppOrProtection,

  /// Over 96 KiB: too big for Bluetooth.
  tooBig,
}

/// Why each waiting message waits (transient, not stored): the bubble explains it under the message.
class WaitReasons {
  WaitReasons._();

  static final instance = WaitReasons._();

  final ValueNotifier<Map<String, WaitReason>> notifier = ValueNotifier(const {});

  WaitReason? of(String messageId) => notifier.value[messageId];

  void set(String messageId, WaitReason? why) {
    final next = {...notifier.value};
    if (why == null) {
      if (next.remove(messageId) == null) return;
    } else {
      next[messageId] = why;
    }
    notifier.value = next;
  }

  /// The words under a waiting message, and whether a Turn on action goes with them.
  static (String, bool) copy(WaitReason? why) => switch (why) {
    WaitReason.noKey => ('Waiting · open Saarthi once with internet to unlock nearby delivery', false),
    WaitReason.bluetoothOff => ('Waiting · Bluetooth is off', true),
    WaitReason.needsAppOrProtection => ('Waiting · nearby delivery needs Saarthi open or protection on', false),
    WaitReason.tooBig || null => ('Waiting for internet', false),
  };
}

enum SendOutcome {
  sent,

  /// A temporary failure (server error): try again on a timer, a limited number of times.
  retryLater,

  /// The backend said no (not a member any more, bad message): stop trying.
  refused,

  /// Offered to phones nearby over Bluetooth; it still goes to the backend when the internet is back.
  queuedNearby,

  /// Nothing can be done until the network changes (or keys arrive): no timer, no attempt counted.
  waitForNetwork,

  /// The internet attempt failed at the network level (socket, timeout). Only RoutingSender sees this:
  /// it turns it into a nearby attempt.
  offline,
}

/// Puts one message on its way (the backend when online, phones nearby otherwise).
abstract interface class ChatSender {
  Future<SendOutcome> send(ChatMessage message);
}

/// The backend's chat endpoints the repository needs besides sending.
abstract interface class ChatBackend {
  Future<List<ChatConversation>> conversations();

  Future<List<ChatMessage>> messages(
    String conversationId, {
    int? before,
    int limit = 50,
  });

  Future<void> markRead(String conversationId, int upTo);

  Future<ChatConversation> openDirect(String peerId);
}

/// The server will not take a relayed message (not a member, bad signature, no signing key): do not try again.
class RelayRefused implements Exception {
  const RelayRefused(this.status);
  final int status;

  @override
  String toString() => 'relay refused ($status)';
}
