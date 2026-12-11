import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart';

import '../../../app/theme/tokens.dart';
import '../../../models/group_model.dart';
import '../../chat/ui/widgets/group_avatar.dart';
import '../../people/group_photos.dart';
import '../../people/person_avatar.dart';

/// How people get into a group, in words.
String visibilityLabel(String raw) => switch (raw.toUpperCase()) {
  'INVITE_ONLY' => 'Invite only',
  'PRIVATE' => 'Private',
  'PUBLIC' => 'Open to join',
  _ => raw.isEmpty ? 'Private' : raw[0].toUpperCase() + raw.substring(1).toLowerCase().replaceAll('_', ' '),
};

/// "1 member", "4 members".
String memberCountLabel(int n) => n == 1 ? '1 member' : '$n members';

/// The group's photo, name, size and how people join. Admins tap the photo for its options;
/// members tap it to look at it, when there is one.
class GroupHero extends StatelessWidget {
  const GroupHero({
    super.key,
    required this.groupId,
    required this.name,
    required this.memberCount,
    required this.visibility,
    required this.isAdmin,
    required this.hasPhoto,
    required this.onPhoto,
    this.busy = false,
    this.photos,
  });

  final String groupId;
  final String name;
  final int memberCount;
  final String visibility;
  final bool isAdmin;
  final bool hasPhoto;
  final VoidCallback onPhoto;

  /// A new photo is going up.
  final bool busy;
  final GroupPhotos? photos;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    const radius = 52.0;
    Widget avatar = Stack(
      clipBehavior: Clip.none,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: scheme.primary.withValues(alpha: 0.35), width: 2),
          ),
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: GroupAvatar(id: groupId, name: name, radius: radius, photos: photos),
          ),
        ),
        if (busy)
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(shape: BoxShape.circle, color: scheme.scrim.withValues(alpha: 0.45)),
              child: const Center(child: SizedBox.square(dimension: 28, child: CircularProgressIndicator(strokeWidth: 3))),
            ),
          ),
        if (isAdmin && !busy)
          Positioned(
            right: 2,
            bottom: 2,
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: scheme.primary,
                shape: BoxShape.circle,
                border: Border.all(color: theme.scaffoldBackgroundColor, width: 3),
              ),
              child: Icon(Iconsax.camera, size: 16, color: scheme.onPrimary),
            ),
          ),
      ],
    );
    final tip = isAdmin ? 'Group photo options' : (hasPhoto ? 'View group photo' : null);
    if (tip != null && !busy) {
      avatar = Tooltip(
        message: tip,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () {
            HapticFeedback.selectionClick();
            onPhoto();
          },
          child: avatar,
        ),
      );
    }
    return Column(
      children: [
        avatar,
        const SizedBox(height: AppSpacing.lg),
        Text(
          name,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800, height: 1.15),
        ),
        const SizedBox(height: AppSpacing.xs + 2),
        Text(
          '${memberCountLabel(memberCount)} · ${visibilityLabel(visibility)}',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

/// One of the round actions under the header.
class GroupAction extends StatelessWidget {
  const GroupAction({super.key, required this.icon, required this.label, required this.onPressed, this.on = false});

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  /// Something running (live location being shared): drawn in the accent.
  final bool on;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: InkWell(
        onTap: onPressed == null
            ? null
            : () {
                HapticFeedback.selectionClick();
                onPressed!();
              },
        borderRadius: AppRadii.lgAll,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs, horizontal: AppSpacing.xs),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: AppMotion.short,
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: on ? scheme.primary : scheme.primary.withValues(alpha: 0.13),
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, size: 24, color: on ? scheme.onPrimary : scheme.primary),
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600, height: 1.2),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The group SOS: one deliberate row, red, apart from the everyday actions.
class GroupSosRow extends StatelessWidget {
  const GroupSosRow({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: Color.alphaBlend(scheme.error.withValues(alpha: 0.10), scheme.surfaceContainer),
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.lgAll,
        side: BorderSide(color: scheme.error.withValues(alpha: 0.4)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          HapticFeedback.mediumImpact();
          onPressed();
        },
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md + 2),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: scheme.error, shape: BoxShape.circle),
                child: Icon(Iconsax.danger, size: 22, color: scheme.onError),
              ),
              const SizedBox(width: AppSpacing.md + 2),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Send group SOS', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text(
                      'Everyone here gets your live location',
                      style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              Icon(Iconsax.arrow_right_3, size: 18, color: scheme.error),
            ],
          ),
        ),
      ),
    );
  }
}

/// Asks before a group SOS goes out; true to send.
Future<bool> confirmGroupSos(BuildContext context, String groupName) async {
  final sent = await showDialog<bool>(
    context: context,
    builder: (context) {
      final scheme = Theme.of(context).colorScheme;
      return AlertDialog(
        icon: Icon(Iconsax.danger, color: scheme.error, size: 28),
        title: Text('Send an SOS to $groupName?'),
        content: const Text(
          'Everyone in this group, your emergency contacts and helpers nearby get your live location '
          'until you stop it.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: scheme.error, foregroundColor: scheme.onError),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Send SOS'),
          ),
        ],
      );
    },
  );
  return sent ?? false;
}

/// What an admin does with the group photo.
enum GroupPhotoAction { view, change, remove }

/// The admin's photo options; null when dismissed.
Future<GroupPhotoAction?> showGroupPhotoActions(BuildContext context, {required bool hasPhoto}) =>
    showModalBottomSheet<GroupPhotoAction>(
      context: context,
      showDragHandle: true,
      builder: (context) {
        final scheme = Theme.of(context).colorScheme;
        Widget option(GroupPhotoAction a, IconData icon, String label, {Color? color}) => ListTile(
          leading: Icon(icon, color: color ?? scheme.onSurface),
          title: Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w600)),
          onTap: () => Navigator.pop(context, a),
        );
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.md),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (hasPhoto) option(GroupPhotoAction.view, Iconsax.eye, 'View photo'),
                option(GroupPhotoAction.change, Iconsax.gallery, hasPhoto ? 'Choose a new photo' : 'Choose a photo'),
                if (hasPhoto) option(GroupPhotoAction.remove, Iconsax.trash, 'Remove photo', color: scheme.error),
              ],
            ),
          ),
        );
      },
    );

/// The group photo, full screen, pinch to zoom.
Future<void> showGroupPhoto(BuildContext context, File photo, String groupName) => showGeneralDialog<void>(
  context: context,
  barrierDismissible: true,
  barrierLabel: 'Close',
  barrierColor: Colors.black.withValues(alpha: 0.92),
  transitionDuration: AppMotion.short,
  pageBuilder: (context, _, _) => SafeArea(
    child: Stack(
      children: [
        Positioned.fill(
          child: InteractiveViewer(
            maxScale: 4,
            child: Center(child: Image.file(photo, fit: BoxFit.contain, semanticLabel: '$groupName group photo')),
          ),
        ),
        Positioned(
          top: AppSpacing.sm,
          right: AppSpacing.sm,
          child: IconButton.filledTonal(
            tooltip: 'Close',
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.close_rounded),
          ),
        ),
      ],
    ),
  ),
  transitionBuilder: (context, a, _, child) => FadeTransition(opacity: a, child: child),
);

/// A section's heading: its name, an optional count beside it and an action at its end.
class GroupSectionHeading extends StatelessWidget {
  const GroupSectionHeading({super.key, required this.title, this.count, this.action});

  final String title;
  final int? count;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.xs, AppSpacing.xl, AppSpacing.xs, AppSpacing.sm),
      child: Row(
        children: [
          Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
          if (count != null) ...[
            const SizedBox(width: AppSpacing.sm),
            Text('$count', style: theme.textTheme.titleMedium?.copyWith(color: scheme.onSurfaceVariant)),
          ],
          const Spacer(),
          ?action,
        ],
      ),
    );
  }
}

/// A plain container for a section's rows (rows inside are not cards of their own).
class GroupPanel extends StatelessWidget {
  const GroupPanel({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final light = theme.brightness == Brightness.light;
    return Material(
      color: light ? scheme.surface : scheme.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.lgAll,
        side: BorderSide(color: light ? scheme.outline : scheme.outlineVariant.withValues(alpha: 0.45)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (final (i, c) in children.indexed) ...[
            if (i > 0) Divider(height: 1, indent: 72, color: scheme.outlineVariant.withValues(alpha: light ? 1 : 0.5)),
            c,
          ],
        ],
      ),
    );
  }
}

/// A member: photo (with an online dot), name, marks for the user and admins, and a way to
/// message them. Long names end in an ellipsis; the marks stay in view.
class GroupMemberRow extends StatelessWidget {
    const GroupMemberRow({super.key, required this.member, required this.onMessage, this.onManage, this.onTap});

  final GroupMemberModel member;
    /// Null when the viewer may not manage this member (or on the viewer's own row).
  final VoidCallback? onManage;
  /// Null on the user's own row.
  final VoidCallback? onMessage;
  /// The whole row: the member's card. Null makes the row plain.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final m = member;
    final admin = m.role.toUpperCase() == 'ADMIN';
    final joined = m.joinedAt > 0 ? DateFormat('d MMM y').format(DateTime.fromMillisecondsSinceEpoch(m.joinedAt)) : null;
    final row = Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.sm, AppSpacing.md),
      child: Row(
        children: [
          PersonAvatar(id: m.touristId, name: m.name, radius: 22, online: m.isOnline),
          const SizedBox(width: AppSpacing.md + 2),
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
                        style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    if (m.isMe) ...[const SizedBox(width: AppSpacing.xs + 2), GroupMark('You', color: scheme.primary)],
                    if (admin) ...[const SizedBox(width: AppSpacing.xs + 2), GroupMark('Admin', color: scheme.tertiary)],
                  ],
                ),
                const SizedBox(height: 3),
                if (m.isOnline)
                  Row(
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(color: scheme.secondary, shape: BoxShape.circle),
                      ),
                      const SizedBox(width: AppSpacing.xs + 1),
                      Text(
                        'Online',
                        style: theme.textTheme.bodySmall?.copyWith(color: scheme.secondary, fontWeight: FontWeight.w600),
                      ),
                    ],
                  )
                else
                  Text(
                    joined == null ? 'Member' : 'Joined $joined',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
              ],
            ),
          ),
                    if (onMessage != null && !m.isMe)
            IconButton(
              tooltip: 'Message ${m.name}',
              onPressed: onMessage,
              icon: Icon(Iconsax.message, size: 20, color: scheme.primary),
            ),
          if (onManage != null)
            IconButton(
              tooltip: 'Manage ${m.name}',
              onPressed: onManage,
              icon: Icon(Iconsax.more, size: 20, color: scheme.onSurfaceVariant),
            )
          else if (onMessage == null || m.isMe)
            const SizedBox(width: AppSpacing.sm),
        ],
      ),
    );
    return onTap == null ? row : InkWell(onTap: onTap, child: row);
  }
}

/// A small label beside a name: You, Admin.
class GroupMark extends StatelessWidget {
  const GroupMark(this.text, {super.key, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs + 3, vertical: 1),
    decoration: BoxDecoration(color: color.withValues(alpha: 0.15), borderRadius: AppRadii.pillAll),
    child: Text(
      text,
      style: Theme.of(context).textTheme.labelSmall?.copyWith(color: color, fontWeight: FontWeight.w800),
    ),
  );
}

/// A setting of the group, read only here.
class GroupInfoRow extends StatelessWidget {
  const GroupInfoRow({super.key, required this.icon, required this.label, required this.value, this.on});

  final IconData icon;
  final String label;
  final String value;

  /// For on/off settings: drawn in the accent when on.
  final bool? on;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.md + 2),
      child: Row(
        children: [
          SizedBox(width: 44, child: Icon(icon, size: 20, color: scheme.onSurfaceVariant)),
          const SizedBox(width: AppSpacing.md),
          Expanded(child: Text(label, style: theme.textTheme.bodyLarge)),
          Text(
            value,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: on == null ? scheme.onSurface : (on! ? scheme.primary : scheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }
}

/// What an admin or the owner can do with a member.
enum GroupMemberAction { makeAdmin, removeAdmin, transferOwnership, remove }

/// The member options the viewer may use; null when dismissed. Role changes and ownership
/// transfer are the owner's; removing a member is also open to admins (the server enforces it).
Future<GroupMemberAction?> showMemberActions(
  BuildContext context,
  GroupMemberModel member, {
  required bool viewerIsOwner,
}) =>
    showModalBottomSheet<GroupMemberAction>(
      context: context,
      showDragHandle: true,
      builder: (context) {
        final theme = Theme.of(context);
        final scheme = theme.colorScheme;
        final admin = member.role.toUpperCase() == 'ADMIN';
        Widget option(GroupMemberAction a, IconData icon, String label, {Color? color}) => ListTile(
          leading: Icon(icon, color: color ?? scheme.onSurface),
          title: Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w600)),
          onTap: () => Navigator.pop(context, a),
        );
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.md),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.sm),
                  child: Text(
                    member.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                  ),
                ),
                if (viewerIsOwner && !admin) option(GroupMemberAction.makeAdmin, Iconsax.shield_tick, 'Make admin'),
                if (viewerIsOwner && admin) option(GroupMemberAction.removeAdmin, Iconsax.shield_cross, 'Remove as admin'),
                if (viewerIsOwner) option(GroupMemberAction.transferOwnership, Iconsax.crown_1, 'Make group owner'),
                option(GroupMemberAction.remove, Iconsax.user_minus, 'Remove from group', color: scheme.error),
              ],
            ),
          ),
        );
      },
    );