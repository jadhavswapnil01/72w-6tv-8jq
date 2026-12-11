import '../mentions.dart' show ChatPerson;
import '../data/chat_models.dart';
import '../transport/chat_transport_selector.dart';
import '../typing.dart' show Typists;

/// What the chat screens need from a signed-in chat ([ChatSession] in the app, fakes in tests).
abstract interface class ChatView {
  String get meId;

  Stream<List<ChatConversation>> watchConversations();

  Stream<List<ChatMessage>> watchMessages(String conversationId);

  /// Conversations where Saarthi is writing an answer.
  Stream<Set<String>> get aiAnswering;

  Set<String> get answeringNow;

  /// Who is typing where (spec §5.21): conversation id -> member id -> name.
  Typists get typingNow;

  Stream<Typists> get typingChanges;

  /// The user is typing in [conversationId] ([on]), or stopped: cleared the box, sent, or left.
  void typing(String conversationId, {required bool on});

  /// A chat, or the chat list, came on screen ([visible]) or left it; [owner] is the screen. While one
  /// is showing, the radio answers phones nearby faster (spec §5.22).
  void onScreen(Object owner, {required bool visible});

  /// How messages go right now: the backend, or phones nearby.
  ChatRoute get route;

  Stream<ChatRoute> get routes;

  Future<ChatMessage> send(ChatDraft draft);

  Future<void> retry(String messageId);

  /// The conversation on screen (null when none): its messages count as read.
  void opened(String? conversationId);

  /// Pull to refresh: conversations from the backend.
  Future<void> refresh();

  /// The newest page of a conversation from the backend.
  Future<void> loadLatest(String conversationId);

  /// A direct conversation with a fellow group member (works offline too).
  Future<ChatConversation> directWith(String peerId, {required String name});

  /// Who else is in a conversation (for @mentions): a group's members, or the other person.
  Future<List<ChatPerson>> members(String conversationId);

  /// Written messages on this phone containing [query], newest first (search in Messages).
  Future<List<ChatMessage>> searchMessages(String query);
}
