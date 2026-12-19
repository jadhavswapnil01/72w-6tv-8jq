import 'package:material_ui/material_ui.dart';
import 'package:iconsax/iconsax.dart';

import '../../../../app/theme/tokens.dart';
import '../../../../utils/app_colors.dart';
import '../../../people/person_avatar.dart';
import '../../data/chat_models.dart';
import '../chat_format.dart';
import 'group_avatar.dart';
import 'typing_dots.dart';
import '../../typing.dart';

/// A card's fill and edge in the Messages list, chosen per theme so cards stand off the page.
({Color fill, Color edge}) listCardColors(ThemeData theme) {
  final scheme = theme.colorScheme;
  return theme.brightness == Brightness.light
      ? (fill: scheme.surface, edge: scheme.outline)
      : (
          fill: scheme.surfaceContainer,
          edge: scheme.outlineVariant.withValues(alpha: 0.45),
        );
}

/// A conversation's picture: the group's photo, the person's, or their initials.
class ConversationAvatar extends StatelessWidget {
  const ConversationAvatar({
    super.key,
    required this.conversation,
    required this.radius,
  });

  final ChatConversation conversation;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final c = conversation;
    if (c.kind == ConversationKind.group)
      return GroupAvatar(id: c.groupId ?? c.id, name: c.title, radius: radius);
    final peer = c.peerId;
    if (peer != null)
      return PersonAvatar(id: peer, name: c.title, radius: radius);
    return CircleAvatar(
      radius: radius,
      backgroundColor: scheme.primary.withValues(alpha: 0.14),
      foregroundColor: scheme.primary,
      child: Text(
        initialsOf(c.title),
        style: theme.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// A conversation in a list: who, the last message and who said it, when, and how many are
/// unread. [boxed] gives it a card of its own (the Messages list); without it, it is a row for a
/// section that is already a card (Home's recent chats).
class ConversationTile extends StatelessWidget {
  const ConversationTile({
    super.key,
    required this.conversation,
    required this.meId,
    required this.now,
    required this.writing,
    required this.onTap,
    this.boxed = false,
    this.typing,
    this.onAvatar,
  });

  final ChatConversation conversation;
  final String meId;
  final DateTime now;
  final bool writing;
  final VoidCallback onTap;

  /// A tap on the picture (it opens large, with what can be done); null: the picture is part of the row.
  final VoidCallback? onAvatar;
  final bool boxed;

  /// "typing" / "Abhinav is typing" while someone is (spec §5.21); shown in place of the last message.
  final String? typing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final c = conversation;
    final last = c.lastMessage;
    final unread = c.unread > 0;
    final time = last?.createdAt ?? c.updatedAt;
    final radius = boxed ? 26.0 : 24.0;

    final picture = ConversationAvatar(conversation: c, radius: radius);
    final avatar = onAvatar == null
        ? picture
        : GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onAvatar,
            child: Semantics(button: true, label: 'Open ${c.title} picture', child: picture),
          );

    final content = Row(
      children: [
        avatar,
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      c.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: unread ? FontWeight.w800 : FontWeight.w600,
                        height: 1.2,
                      ),
                    ),
                  ),
                  if (time > 0) ...[
                    const SizedBox(width: AppSpacing.sm),
                    Text(
                      listTime(
                        time,
                        now,
                        use24h: MediaQuery.alwaysUse24HourFormatOf(context),
                      ),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: unread
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                        fontWeight: unread ? FontWeight.w800 : FontWeight.w500,
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: AppSpacing.xxs + 1),
              Row(
                children: [
                  Expanded(
                    child: _Preview(
                      conversation: c,
                      meId: meId,
                      writing: writing,
                      typing: typing,
                      unread: unread,
                    ),
                  ),
                  if (unread) ...[
                    const SizedBox(width: AppSpacing.sm),
                    Container(
                      constraints: const BoxConstraints(minWidth: 22),
                      height: 22,
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.xs + 2,
                      ),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: scheme.primary,
                        borderRadius: AppRadii.pillAll,
                      ),
                      child: Text(
                        c.unread > 99 ? '99+' : '${c.unread}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onPrimary,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ],
    );

    if (!boxed) {
      return InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.md,
          ),
          child: content,
        ),
      );
    }
    // A card that reads on the page in both themes (white on the light grey page, a raised slate on
    // the dark one); unread chats are lifted out of the rest with the accent.
    final card = listCardColors(theme);
    final fill = unread
        ? Color.alphaBlend(scheme.primary.withValues(alpha: 0.07), card.fill)
        : card.fill;
    final edge = unread ? scheme.primary.withValues(alpha: 0.35) : card.edge;
    return Material(
      color: fill,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.lgAll,
        side: BorderSide(color: edge),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            AppSpacing.md,
            AppSpacing.md + 2,
            AppSpacing.md,
          ),
          child: content,
        ),
      ),
    );
  }
}

/// Rebuilds [builder] with the "typing" words for [conversation] (null when nobody is typing there).
class ConversationTyping extends StatelessWidget {
  const ConversationTyping({
    super.key,
    required this.typists,
    required this.now,
    required this.conversation,
    required this.builder,
  });

  final Stream<Typists> typists;
  final Typists now;
  final ChatConversation conversation;
  final Widget Function(BuildContext context, String? typing) builder;

  @override
  Widget build(BuildContext context) => StreamBuilder<Typists>(
    stream: typists,
    initialData: now,
    builder: (context, snap) => builder(
      context,
      typingLabel(
        snap.data?[conversation.id]?.values ?? const <String>[],
        group: conversation.kind == ConversationKind.group,
      ),
    ),
  );
}

/// The last message: who said it in full ink, what in the muted colour; a note on how it went
/// when it was the user's own.
class _Preview extends StatelessWidget {
  const _Preview({
    this.typing,
    required this.conversation,
    required this.meId,
    required this.writing,
    required this.unread,
  });

  final ChatConversation conversation;
  final String meId;
  final bool writing;
  final String? typing;
  final bool unread;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final c = conversation;
    final last = c.lastMessage;
    final group = c.kind == ConversationKind.group;
    final base = theme.textTheme.bodyMedium?.copyWith(
      color: unread
          ? scheme.onSurface.withValues(alpha: 0.85)
          : scheme.onSurfaceVariant,
      height: 1.3,
    );
    if (writing) {
      return Row(
        children: [
          Icon(Iconsax.magic_star, size: 14, color: scheme.tertiary),
          const SizedBox(width: AppSpacing.xs),
          Expanded(
            child: Text(
              'Saarthi is writing',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: base?.copyWith(
                color: scheme.tertiary,
                fontStyle: FontStyle.italic,
              ),
            ),
          ),
        ],
      );
    }
    if (typing case final words?) {
      return Row(
        children: [
          Flexible(
            child: Text(
              words,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: base?.copyWith(
                color: scheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 3),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: TypingDots(color: scheme.primary),
          ),
        ],
      );
    }
    if (last == null) {
      return Text(
        group ? 'Group chat' : 'Say hello',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: base,
      );
    }
    final p = previewParts(last, meId: meId, group: group);
    final mine = last.senderId == meId && last.kind != ChatKind.ai;
    // My last message shows its ticks (spec §5.20): clock, one tick, two ticks, two blue ticks.
    final IconData? lead = switch (last) {
      _ when mine && last.state == DeliveryState.failed => Iconsax.info_circle,
      _
          when mine &&
              (last.state == DeliveryState.sending ||
                  last.state == DeliveryState.waiting) =>
        Iconsax.clock,
      _
          when mine &&
              (last.state == DeliveryState.nearby ||
                  last.state == DeliveryState.sent) =>
        Icons.done_rounded,
      _
          when mine &&
              (last.state == DeliveryState.delivered ||
                  last.state == DeliveryState.read) =>
        Icons.done_all_rounded,
      _ when last.kind == ChatKind.voice => Iconsax.microphone_2,
      _ => null,
    };
    final leadColor = switch (last.state) {
      DeliveryState.failed when mine => scheme.error,
      DeliveryState.read when mine => AppColors.readTickFor(theme.brightness),
      _ => scheme.onSurfaceVariant,
    };
    return Row(
      children: [
        if (lead != null) ...[
          Icon(lead, size: 15, color: leadColor),
          const SizedBox(width: AppSpacing.xs),
        ],
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                if (p.who != null)
                  TextSpan(
                    text: '${p.who}: ',
                    style: TextStyle(
                      color: last.kind == ChatKind.ai
                          ? scheme.tertiary
                          : scheme.onSurface.withValues(alpha: 0.9),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                TextSpan(text: p.text),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: base,
          ),
        ),
      ],
    );
  }
}
