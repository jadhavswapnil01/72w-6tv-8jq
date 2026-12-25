// lib/features/groups/ui/group_exit.dart
//
// NEW FILE (R1). The leave / delete flow shared by the Groups list and the group page:
// owner => delete, anyone else (admins included) => leave. Decided from the group's owner id,
// not from the role.

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:iconsax/iconsax.dart';

import '../../../models/group_model.dart';
import '../group_repository.dart';

/// Asks, then leaves or deletes [group]. True when the group is gone from this phone
/// (even if the server still has to be told: the snackbar then offers Undo).
Future<bool> confirmAndExitGroup(BuildContext context, GroupModel group) async {
  final repo = GroupRepository.instance;
  final messenger = ScaffoldMessenger.of(context);
  final scheme = Theme.of(context).colorScheme;

  void say(String text, {bool error = false, SnackBarAction? action}) => messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(text, style: error ? TextStyle(color: scheme.onErrorContainer) : null),
        backgroundColor: error ? scheme.errorContainer : null,
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: error || action != null ? 6 : 3),
        persist: action != null && MediaQuery.accessibleNavigationOf(messenger.context),
        action: action,
      ),
    );

  final me = await repo.currentUserId();
  if (!context.mounted) return false;
  if (me == null) {
    say('Could not verify your identity. Try again.', error: true);
    return false;
  }
  final owner = group.isOwnedBy(me);
  final name = group.name;

  final sure = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      icon: Icon(owner ? Iconsax.trash : Iconsax.logout, color: scheme.error, size: 28),
      title: Text(owner ? 'Delete "$name"?' : 'Leave "$name"?'),
      content: Text(
        owner
            ? 'You started this group, so leaving means deleting it. It is removed for everyone, with its chat. '
                'This cannot be undone. To leave without deleting, make someone else the owner first.'
            : 'You will stop getting its chat, SOS alerts and live locations. '
                'You can join again with a new invite.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: scheme.error, foregroundColor: scheme.onError),
          onPressed: () => Navigator.pop(context, true),
          child: Text(owner ? 'Delete group' : 'Leave group'),
        ),
      ],
    ),
  );
  if (sure != true) return false;

  final result = await repo.exit(group, owner: owner);
  switch (result.state) {
    case GroupExitState.synced:
      say(owner ? 'Deleted "$name"' : 'You left "$name"');
      return true;
    case GroupExitState.queued:
      say(
        owner
            ? '"$name" will be deleted when you are back online.'
            : 'You left "$name". This finishes when you are back online.',
        action: SnackBarAction(label: 'Undo', onPressed: () => unawaited(repo.undo(group.groupId))),
      );
      return true;
    case GroupExitState.refused:
      say('Could not ${owner ? 'delete' : 'leave'} "$name": ${result.reason}', error: true);
      return false;
  }
}