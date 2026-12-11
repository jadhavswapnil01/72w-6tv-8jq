import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';

import '../../../app/routes.dart';
import '../../../app/theme/tokens.dart';
import '../chat_service.dart';
import '../data/chat_models.dart';
import 'chat_sections.dart';
import 'chat_view.dart';
import 'widgets/conversation_tile.dart';

/// Home's "Recent chats": the latest group and direct conversations, unread counted, one tap
/// into each. Nothing shows until there is a conversation.
class RecentChats extends StatelessWidget {
  const RecentChats({
    super.key,
    this.view,
    this.onOpen,
    this.onSeeAll,
    this.now,
  });

  /// The chat to show (the signed-in session when left out).
  final ChatView? view;
  final ValueChanged<String>? onOpen;
  final VoidCallback? onSeeAll;
  final DateTime Function()? now;

  static const _max = 3;

  @override
  Widget build(BuildContext context) {
    final given = view;
    if (given != null)
      return _Body(
        view: given,
        onOpen: onOpen,
        onSeeAll: onSeeAll,
        now: now ?? DateTime.now,
      );
    return ValueListenableBuilder(
      valueListenable: ChatService.instance.current,
      builder: (context, session, _) => session == null
          ? const SizedBox.shrink()
          : _Body(
              view: session,
              onOpen: onOpen,
              onSeeAll: onSeeAll,
              now: now ?? DateTime.now,
            ),
    );
  }
}

/// [all] as Home lists them: written-in conversations, newest activity first.
List<ChatConversation> recentConversations(Iterable<ChatConversation> all) => [
  ...all.where(
    (c) => c.kind != ConversationKind.direct || c.lastMessage != null,
  ),
]..sort((a, b) => _at(b).compareTo(_at(a)));

int _at(ChatConversation c) => c.lastMessage?.createdAt ?? c.updatedAt;

class _Body extends StatefulWidget {
  const _Body({
    required this.view,
    required this.now,
    this.onOpen,
    this.onSeeAll,
  });

  final ChatView view;
  final DateTime Function() now;
  final ValueChanged<String>? onOpen;
  final VoidCallback? onSeeAll;

  @override
  State<_Body> createState() => _BodyState();
}

class _BodyState extends State<_Body> {
  late Stream<List<ChatConversation>> _conversations = widget.view
      .watchConversations();

  @override
  void didUpdateWidget(_Body old) {
    super.didUpdateWidget(old);
    if (!identical(old.view, widget.view))
      _conversations = widget.view.watchConversations();
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<List<ChatConversation>>(
    stream: _conversations,
    builder: (context, snap) {
      final recent = recentConversations(snap.data ?? const []);
      if (recent.isEmpty) return const SizedBox.shrink();
      final theme = Theme.of(context);
      final scheme = theme.colorScheme;
      final open =
          widget.onOpen ?? (id) => context.push(Routes.conversation(id));
      return Container(
        decoration: BoxDecoration(
          color: scheme.surfaceContainer,
          borderRadius: AppRadii.lgAll,
          border: Border.all(
            color: scheme.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.sm,
                AppSpacing.xs,
                0,
              ),
              child: Row(
                children: [
                  Icon(Iconsax.messages_2, size: 20, color: scheme.primary),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      'Recent chats',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed:
                        widget.onSeeAll ??
                        () {
                          ChatSections.current.value = ChatSection.messages;
                          context.go(Routes.chat);
                        },
                    child: const Text('See all'),
                  ),
                ],
              ),
            ),
            for (final c in recent.take(RecentChats._max))
              ConversationTyping(
                typists: widget.view.typingChanges,
                now: widget.view.typingNow,
                conversation: c,
                builder: (context, typing) => ConversationTile(
                  conversation: c,
                  meId: widget.view.meId,
                  now: widget.now(),
                  writing: false,
                  typing: typing,
                  onTap: () => open(c.id),
                ),
              ),
            const SizedBox(height: AppSpacing.xs),
          ],
        ),
      );
    },
  );
}
