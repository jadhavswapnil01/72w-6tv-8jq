import 'package:cryptography/cryptography.dart';
import 'package:tourist_safety/features/chat/data/chat_models.dart';

const me = 'me-1';
const friend = 'friend-2';
const groupCid = 'g-1';

class FakeBackend implements ChatBackend {
  List<ChatConversation> serverConversations = [];
  final List<ChatMessage> page = [];
  final reads = <String>[];

  @override
  Future<List<ChatConversation>> conversations() async {
    if (!reachable) throw Exception('offline');
    return serverConversations;
  }

  @override
  Future<List<ChatMessage>> messages(
    String conversationId, {
    int? before,
    int limit = 50,
  }) async => page.where((m) => m.conversationId == conversationId).toList();

  @override
  Future<void> markRead(String conversationId, int upTo) async =>
      reads.add('$conversationId<=$upTo');

  bool reachable = true;
  final directs = <String>[];

  @override
  Future<ChatConversation> openDirect(String peerId) async {
    if (!reachable) throw Exception('offline');
    directs.add(peerId);
    return ChatConversation(
      id: 'dm-x',
      kind: ConversationKind.direct,
      title: 'Asha',
      peerId: peerId,
      updatedAt: 1,
    );
  }
}

/// Sends through a script of outcomes: each call takes the next one (the last one repeats).
class ScriptedSender implements ChatSender {
  ScriptedSender(this.outcomes);
  final List<SendOutcome> outcomes;
  final sent = <String>[];

  @override
  Future<SendOutcome> send(ChatMessage message) async {
    sent.add(message.id);
    return outcomes.length > 1 ? outcomes.removeAt(0) : outcomes.first;
  }
}

ChatMessage incoming(
  String id,
  int at, {
  String from = friend,
  String conv = groupCid,
  String body = 'hi',
}) => ChatMessage(
  id: id,
  conversationId: conv,
  senderId: from,
  senderName: 'Asha',
  kind: ChatKind.text,
  body: body,
  origin: ChatOrigin.online,
  createdAt: at,
  state: DeliveryState.received,
);

/// Waits (at most 2 s) for a condition the database isolate makes true.
Future<void> eventually(bool Function() ok) async {
  for (var i = 0; i < 200 && !ok(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// Lets queued database and stream work finish (for checks that something did not happen).
Future<void> settle() =>
    Future<void>.delayed(const Duration(milliseconds: 300));

Future<SimpleKeyPair> testPair() => X25519().newKeyPair();
