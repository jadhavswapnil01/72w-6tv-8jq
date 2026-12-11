// lib/core/permissions/contextual_prompts.dart  -- NEW FILE
//
// Permissions asked at a meaningful moment, in the app, with a reason:
//   askNotificationsInContext  - when the user joins/creates a group (not at start-up)
//   ensureLocationInContext    - map "my location", home "turn on location": permission dialog, then
//                                Google's in-app "turn on device location" dialog (no jump to Settings)
//   confirmOpenSettings        - the ONLY time we send the user to Settings: Android will not show the
//                                permission dialog again (blocked), so we say exactly what to tap first.
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:iconsax/iconsax.dart';

import '../../features/guardian/guardian_session.dart';
import '../storage/prefs_string_store.dart';
import 'permission_orchestrator.dart';
import 'system_permissions.dart';

const _notifAskedKey = 'prompt_notifications_asked_at';

/// Explains why, then asks for the notification permission (Android 13+; older Android: no-op).
/// Asks at most once every 3 days unless [force] (Android stops showing its dialog after two
/// refusals, so each ask has to count). Returns true when notifications are allowed.
Future<bool> askNotificationsInContext(BuildContext context, {required String reason, bool force = false}) async {
  final report = await permissions.report(Feature.notifications);
  if (report.ready) return true;
  final store = PrefsStringStore();
  if (!force) {
    final asked = int.tryParse(await store.read(_notifAskedKey) ?? '');
    if (asked != null && DateTime.now().millisecondsSinceEpoch - asked < const Duration(days: 3).inMilliseconds) {
      return false;
    }
  }
  if (!context.mounted) return false;
  final go = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => _AskSheet(
      icon: Iconsax.notification,
      title: 'Turn on notifications?',
      body: reason,
      yes: 'Turn on',
      no: 'Not now',
    ),
  );
  await store.write(_notifAskedKey, '${DateTime.now().millisecondsSinceEpoch}');
  if (go != true) return false;
  if (report.states[Need.notifications] == NeedState.blocked) {
    if (!context.mounted || !await confirmOpenSettings(context, Need.notifications)) return false;
  }
  return (await permissions.fix(Feature.notifications, Need.notifications)).ready;
}

/// Location permission, then the device-location switch, both through in-app dialogs.
/// Returns true when both are on. A blocked permission goes to Settings only after [confirmOpenSettings].
Future<bool> ensureLocationInContext(BuildContext context) async {
  var report = await permissions.report(Feature.guardian);
  if (report.states[Need.location] != NeedState.granted) {
    if (report.states[Need.location] == NeedState.blocked) {
      if (!context.mounted || !await confirmOpenSettings(context, Need.location)) return false;
    }
    report = await permissions.fix(Feature.guardian, Need.location);
    if (report.states[Need.location] != NeedState.granted) return false;
  }
  if (report.states[Need.locationServices] != NeedState.granted) {
    report = await permissions.fix(Feature.guardian, Need.locationServices);
  }
  unawaited(reapplyGuardian()); // protection that is on picks up what is now allowed
  return report.states[Need.location] == NeedState.granted &&
      report.states[Need.locationServices] == NeedState.granted;
}

/// "Android won't ask again": say what to tap in Settings, then (on OK) let the caller open it.
Future<bool> confirmOpenSettings(BuildContext context, Need need) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Allow it in Settings'),
      content: Text(blockedGuide(need)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Not now')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Open Settings')),
      ],
    ),
  );
  return ok == true;
}

/// What to tap once Android's own screen is open.
String blockedGuide(Need need) => switch (need) {
      Need.location =>
        'Android will not show the location question again. In Settings open Permissions > Location and choose '
            '"Allow only while using the app".',
      Need.backgroundLocation =>
        'In Settings open Permissions > Location and choose "Allow all the time".',
      Need.notifications => 'In Settings open Notifications and turn on "All Saarthi notifications".',
      Need.activity => 'In Settings open Permissions > Physical activity and choose "Allow".',
      Need.nearby => 'In Settings open Permissions > Nearby devices and choose "Allow".',
      _ => 'Android will not show this question again. Turn it on in Settings.',
    };

class _AskSheet extends StatelessWidget {
  const _AskSheet({required this.icon, required this.title, required this.body, required this.yes, required this.no});

  final IconData icon;
  final String title;
  final String body;
  final String yes;
  final String no;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Icon(icon, size: 32, color: theme.colorScheme.primary),
            const SizedBox(height: 12),
            Text(title, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(body, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            const SizedBox(height: 20),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(yes)),
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(no)),
          ],
        ),
      ),
    );
  }
}
