import 'package:material_ui/material_ui.dart';

import '../../../../app/theme/tokens.dart';
import '../../data/chat_models.dart';
import '../../mentions.dart' show mentionMark;
import '../chat_format.dart';
import 'conversation_tile.dart';

/// A message found by a search in Messages: the chat it is in, who said it, the words around the
/// match with the match standing out, and when. A tap opens the chat.
class MessageHitTile extends StatelessWidget {
  const MessageHitTile({
    super.key,
    required this.message,
    required this.conversation,
    required this.query,
    required this.meId,
    required this.now,
    required this.onTap,
  });

  final ChatMessage message;
  final ChatConversation conversation;
  final String query;
  final String meId;
  final DateTime now;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final parts = previewParts(
      message,
      meId: meId,
      group: conversation.kind == ConversationKind.group,
    );
    final said = snippetAround(parts.text.replaceAll(mentionMark, ''), query);
    final base = theme.textTheme.bodyMedium?.copyWith(
      color: scheme.onSurfaceVariant,
      height: 1.35,
    );
    final hit = base?.copyWith(
      color: scheme.onSurface,
      fontWeight: FontWeight.w800,
      backgroundColor: scheme.primary.withValues(alpha: 0.18),
    );

    final spans = <TextSpan>[
      if (parts.who case final who?) ...[
        TextSpan(
          text: who,
          style: base?.copyWith(
            fontWeight: FontWeight.w700,
            color: message.kind == ChatKind.ai
                ? scheme.tertiary
                : scheme.onSurface,
          ),
        ),
        const TextSpan(text: ': '),
      ],
    ];
    var at = 0;
    for (final (start, end) in matchRanges(said, query)) {
      if (start > at) spans.add(TextSpan(text: said.substring(at, start)));
      spans.add(TextSpan(text: said.substring(start, end), style: hit));
      at = end;
    }
    if (at < said.length) spans.add(TextSpan(text: said.substring(at)));

    final card = listCardColors(theme);
    return Material(
      color: card.fill,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.lgAll,
        side: BorderSide(color: card.edge),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ConversationAvatar(conversation: conversation, radius: 22),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            conversation.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Text(
                          listTime(
                            message.createdAt,
                            now,
                            use24h: MediaQuery.alwaysUse24HourFormatOf(context),
                          ),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xxs + 1),
                    Text.rich(
                      TextSpan(style: base, children: spans),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
