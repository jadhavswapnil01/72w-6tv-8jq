import 'package:material_ui/material_ui.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/ui/shared_avatar.dart';
import '../../../models/group_model.dart';
import '../../chat/ui/widgets/conversation_tile.dart' show listCardColors;
import '../../chat/ui/widgets/group_avatar.dart';
import '../../people/group_photos.dart';
import 'group_page_parts.dart';

/// A group in the Groups list: its photo, name, size and how people join, and whether the user
/// runs it. Drawn like the chats in Messages, from the theme, so it follows light and dark.
class GroupCard extends StatelessWidget {
  const GroupCard({super.key, required this.group, required this.onTap, this.menu, this.photos});

  final GroupModel group;
  final VoidCallback onTap;

  /// The group's options (invite, settings, leave), at the end of the card.
  final Widget? menu;

  /// Where photos come from (the app's cache when left out).
  final GroupPhotos? photos;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final card = listCardColors(theme);
    final admin = group.myRole.toUpperCase() == 'ADMIN';
    return Material(
      color: card.fill,
      shape: RoundedRectangleBorder(borderRadius: AppRadii.lgAll, side: BorderSide(color: card.edge)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, menu == null ? AppSpacing.md : AppSpacing.xs, AppSpacing.md),
          child: Row(
            children: [
              SharedAvatar(
                tag: AvatarTags.group(group.groupId),
                size: 52,
                builder: (s) => GroupAvatar(id: group.groupId, name: group.name, radius: s / 2, photos: photos),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            group.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700, height: 1.2),
                          ),
                        ),
                        if (admin) ...[
                          const SizedBox(width: AppSpacing.xs + 2),
                          GroupMark('Admin', color: scheme.tertiary),
                        ],
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xxs + 1),
                    Text(
                      '${memberCountLabel(group.memberCount)} · ${visibilityLabel(group.visibility)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              ?menu,
            ],
          ),
        ),
      ),
    );
  }
}
