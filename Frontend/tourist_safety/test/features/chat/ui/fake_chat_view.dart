import 'package:tourist_safety/features/chat/mentions.dart';
import 'dart:async';

import 'package:tourist_safety/features/chat/data/chat_models.dart';
import 'package:tourist_safety/features/chat/transport/chat_transport_selector.dart';
import 'package:tourist_safety/features/chat/typing.dart';
import 'package:tourist_safety/features/chat/ui/chat_view.dart';

class FakeChatView implements ChatView {
  FakeChatView({
    this.conversations = const [],
    Map<String, List<ChatMessage>>? messages,
  }) : messages = messages ?? {};

  List<ChatConversation> conversations;
  final Map<String, List<ChatMessage>> messages;
  final sent = <ChatDraft>[];
  final retried = <String>[];
  final openedLog = <String?>[];
  final directs = <String>[];
  final _answering = StreamController<Set<String>>.broadcast();
  final _routes = StreamController<ChatRoute>.broadcast();
  Set<String> answering = {};

  /// Still reading the phone's database: the streams have not emitted yet.
  bool loading = false;
  final _never = StreamController<Never>.broadcast();

  @override
  ChatRoute route = ChatRoute.internet;

  void setAnswering(Set<String> s) {
    answering = s;
    _answering.add(s);
  }

  void setRoute(ChatRoute r) {
    route = r;
    _routes.add(r);
  }

  @override
  String get meId => 'me';

  @override
  Stream<List<ChatConversation>> watchConversations() =>
      loading ? _never.stream : Stream.value(conversations);

  @override
  Stream<List<ChatMessage>> watchMessages(String conversationId) => loading
      ? _never.stream
      : Stream.value(messages[conversationId] ?? const []);

  @override
  Stream<Set<String>> get aiAnswering => _answering.stream;

  @override
  Set<String> get answeringNow => answering;

  @override
  Stream<ChatRoute> get routes => _routes.stream;

  final _typists = StreamController<Typists>.broadcast();
  Typists typists = {};
  final typingLog = <(String, bool)>[];

  void setTyping(Typists t) {
    typists = t;
    _typists.add(t);
  }

  @override
  Typists get typingNow => typists;

  @override
  Stream<Typists> get typingChanges => _typists.stream;

  @override
  void typing(String conversationId, {required bool on}) =>
      typingLog.add((conversationId, on));

  @override
  Future<ChatMessage> send(ChatDraft draft) async {
    sent.add(draft);
    return ChatMessage(
      id: 'new',
      conversationId: draft.conversationId,
      senderId: 'me',
      kind: draft.kind,
      body: draft.body,
      origin: ChatOrigin.online,
      createdAt: 1,
      state: DeliveryState.sending,
    );
  }

  @override
  Future<void> retry(String messageId) async => retried.add(messageId);

  @override
  void opened(String? conversationId) => openedLog.add(conversationId);

  final onScreenLog = <(Object, bool)>[];

  @override
  void onScreen(Object owner, {required bool visible}) =>
      onScreenLog.add((owner, visible));

  @override
  Future<void> refresh() async {}

  @override
  Future<void> loadLatest(String conversationId) async {}

  @override
  Future<ChatConversation> directWith(
    String peerId, {
    required String name,
  }) async {
    directs.add(peerId);
    return ChatConversation(
      id: 'dm-$peerId',
      kind: ConversationKind.direct,
      title: name,
      peerId: peerId,
      updatedAt: 1,
    );
  }

  /// Who else is in each conversation.
  List<ChatPerson> people = const [];

  @override
  Future<List<ChatPerson>> members(String conversationId) async => people;

  /// Written messages containing the query, newest first (as the phone's database does).
  @override
  Future<List<ChatMessage>> searchMessages(String query) async {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    return [
      for (final list in messages.values)
        for (final m in list)
          if ((m.body ?? '')
              .replaceAll(mentionMark, '')
              .toLowerCase()
              .contains(q))
            m,
    ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }
}
