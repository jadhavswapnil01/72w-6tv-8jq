// lib/features/groups/ui/group_member_card.dart
import 'package:material_ui/material_ui.dart';
import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart';
import 'package:tourist_safety/app/theme/tokens.dart';
import 'package:tourist_safety/core/ui/presentation.dart';
import 'package:tourist_safety/features/groups/ui/group_page_parts.dart' show GroupMark;
import 'package:tourist_safety/features/people/person_avatar.dart';
import 'package:tourist_safety/models/group_model.dart';

/// What the user chose on a member's card.
enum MemberAction { message, profile, makeAdmin, removeAdmin, handOver, remove }

/// A glance at a member (bottom card) with what the user may do with them. Null when dismissed.
/// [viewerIsAdmin] adds the admin actions; nobody gets them on their own row.
Future<MemberAction?> showMemberCard(
  BuildContext context, {
  required GroupMemberModel member,
  required bool viewerIsAdmin,
}) {
  return showQuickCard<MemberAction>(
    context,
    padded: false,
    builder: (context) => _MemberCard(member: member, viewerIsAdmin: viewerIsAdmin),
  );
}

class _MemberCard extends StatelessWidget {
  const _MemberCard({required this.member, required this.viewerIsAdmin});

  final GroupMemberModel member;
  final bool viewerIsAdmin;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final m = member;
    final admin = m.role.toUpperCase() == 'ADMIN';
    final joined = m.joinedAt > 0 ? 'Joined ${DateFormat('d MMM y').format(DateTime.fromMillisecondsSinceEpoch(m.joinedAt))}' : 'Member';

    Widget tile(IconData icon, String label, MemberAction action, {bool danger = false}) => ListTile(
      leading: Icon(icon, color: danger ? scheme.error : scheme.onSurface),
      title: Text(label, style: TextStyle(fontWeight: FontWeight.w600, color: danger ? scheme.error : null)),
      onTap: () => Navigator.pop(context, action),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            children: [
              PersonAvatar(id: m.touristId, name: m.name, radius: 28, online: m.isOnline),
              const SizedBox(width: AppSpacing.lg),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            m.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                          ),
                        ),
                        if (m.isMe) ...[const SizedBox(width: AppSpacing.xs + 2), GroupMark('You', color: scheme.primary)],
                        if (admin) ...[const SizedBox(width: AppSpacing.xs + 2), GroupMark('Admin', color: scheme.tertiary)],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      m.isOnline ? 'Online' : joined,
                      style: theme.textTheme.bodySmall?.copyWith(color: m.isOnline ? scheme.secondary : scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        const Divider(height: 1),
        if (!m.isMe) tile(Iconsax.message, 'Message', MemberAction.message),
        tile(Iconsax.user, m.isMe ? 'Your profile' : 'View profile', MemberAction.profile),
        if (viewerIsAdmin && !m.isMe) ...[
          if (admin)
            tile(Icons.admin_panel_settings_outlined, 'Remove as admin', MemberAction.removeAdmin)
          else
            tile(Icons.admin_panel_settings_outlined, 'Make admin', MemberAction.makeAdmin),
          tile(Icons.swap_horiz_rounded, 'Hand the group over to ${m.name}', MemberAction.handOver),
          tile(Icons.person_remove_outlined, 'Remove from group', MemberAction.remove, danger: true),
        ],
      ],
    );
  }
}
