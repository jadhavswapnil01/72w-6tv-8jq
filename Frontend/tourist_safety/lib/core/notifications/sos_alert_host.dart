import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:iconsax/iconsax.dart';

import '../../app/router.dart' show rootNavigatorKey;
import '../../app/routes.dart';
import '../../app/shell/shell_tabs.dart';
import '../../utils/app_colors.dart';
import '../push/push_channels.dart';
import 'app_events.dart';
import 'app_notifications.dart';

/// Someone's SOS, as far as the UI needs it.
@immutable
class SosAlert {
  const SosAlert({required this.key, required this.title, this.body, this.latitude, this.longitude, this.route});

  /// One per person/SOS: a repeat with the same key updates the entry instead of adding one.
  final String key;
  final String title;
  final String? body;
  final double? latitude;
  final double? longitude;
  final String? route;

  String get notificationTag => 'sos-$key';
}

/// Shows group/mesh SOS alerts:
///  * ONE dialog at a time. More SOS while it is open update its list (no stacking).
///  * A system notification on the alarm channel (alarm sound + vibration pattern), also while
///    the app is open, because a dialog alone makes no sound.
///  * While the app is not in front the server push (FCM) already notifies; the dialog then
///    opens when the app comes back to the front.
class GroupSosAlerts {
  GroupSosAlerts._();
  static final GroupSosAlerts instance = GroupSosAlerts._();

  final ValueNotifier<List<SosAlert>> _alerts = ValueNotifier<List<SosAlert>>(const []);
  AppLifecycleListener? _lifecycle;
  bool _open = false;
  bool _retryScheduled = false;

  /// Call once (idempotent): opens a pending dialog when the app returns to the front.
  void attach() => _lifecycle ??= AppLifecycleListener(onResume: _present);

  void detach() {
    _lifecycle?.dispose();
    _lifecycle = null;
  }

  void show(SosAlert alert) {
    _alerts.value = [alert, ..._alerts.value.where((a) => a.key != alert.key)];
    if (!AppEvents.instance.inForeground) return; // FCM covers; dialog opens on resume
    unawaited(_notify(alert));
    _present();
  }

  /// The SOS ended (resolved/cancelled): drop it and its notification.
  void resolve(String key) {
    final tag = 'sos-$key';
    _alerts.value = _alerts.value.where((a) => a.key != key).toList();
    unawaited(AppNotifications.instance.cancel(tag));
  }

  void clear() {
    for (final a in _alerts.value) {
      unawaited(AppNotifications.instance.cancel(a.notificationTag));
    }
    _alerts.value = const [];
  }

  Future<void> _notify(SosAlert a) => AppNotifications.instance.showPush(
        title: a.title,
        body: a.body,
        channelId: PushChannels.sos,
        tag: a.notificationTag,
        route: a.route ?? Routes.tabs[ShellTabs.groups],
        fullScreen: AppNotifications.sosFullScreenIntent,
      );

  void _present() {
    if (_open || _alerts.value.isEmpty) return;
    final context = rootNavigatorKey.currentContext;
    if (context == null) {
      if (_retryScheduled) return;
      _retryScheduled = true;
      Future<void>.delayed(const Duration(seconds: 1), () {
        _retryScheduled = false;
        _present();
      });
      return;
    }
    _open = true;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => _SosDialog(
        alerts: _alerts,
        onDismiss: () {
          Navigator.of(dialogContext).pop();
          clear();
        },
        onView: (latest) {
          Navigator.of(dialogContext).pop();
          final route = latest.route ?? Routes.tabs[ShellTabs.groups];
          clear();
          AppNotifications.instance.dispatcher.dispatch(actionId: null, payload: route);
        },
      ),
    ).whenComplete(() => _open = false);
  }
}

class _SosDialog extends StatelessWidget {
  const _SosDialog({required this.alerts, required this.onDismiss, required this.onView});

  final ValueListenable<List<SosAlert>> alerts;
  final VoidCallback onDismiss;
  final ValueChanged<SosAlert> onView;

  static const _maxShown = 4;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List<SosAlert>>(
        valueListenable: alerts,
        builder: (context, list, _) {
          if (list.isEmpty) return const SizedBox.shrink();
          final shown = list.take(_maxShown).toList();
          final more = list.length - shown.length;
          return AlertDialog(
            backgroundColor: AppColors.surface,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                Icon(Iconsax.danger, color: AppColors.error, size: 28),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    list.length > 1 ? 'Group emergencies (${list.length})' : 'Group emergency',
                    style: TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: double.maxFinite,
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final a in shown) _AlertTile(alert: a),
                  if (more > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text('and $more more', style: TextStyle(color: AppColors.textSecondary, fontSize: 13)),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: onDismiss, child: const Text('Dismiss')),
              ElevatedButton(
                onPressed: () => onView(list.first),
                style: ElevatedButton.styleFrom(backgroundColor: AppColors.error, foregroundColor: Colors.white),
                child: const Text('View details'),
              ),
            ],
          );
        },
      );
}

class _AlertTile extends StatelessWidget {
  const _AlertTile({required this.alert});

  final SosAlert alert;

  @override
  Widget build(BuildContext context) {
    final hasLocation = alert.latitude != null && alert.longitude != null;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.error.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.error.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(alert.title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
          if (hasLocation) ...[
            const SizedBox(height: 4),
            Text(
              '${alert.latitude!.toStringAsFixed(6)}, ${alert.longitude!.toStringAsFixed(6)}',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.error),
            ),
          ],
          if ((alert.body ?? '').isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(alert.body!, style: TextStyle(fontSize: 13, color: AppColors.textPrimary)),
          ],
        ],
      ),
    );
  }
}
