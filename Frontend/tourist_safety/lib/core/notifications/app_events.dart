import 'dart:async';

import 'package:flutter/widgets.dart';

import 'app_event.dart';
import 'app_notifications.dart';
import 'in_app_banner.dart';

/// The single pipeline for "something happened later" feedback.
///
/// * App in front  -> in-app banner ([InAppBanner]); `critical` events also post the system
///   notification so the channel's sound/vibration is heard.
/// * App not in front -> system notification on the event's channel with a route to the
///   result, unless [AppEvent.pushCovers] says another mechanism already notifies.
///
/// Replaces the ad-hoc SnackBars that only the screen that started the work could show.
class AppEvents {
  AppEvents._();
  static final AppEvents instance = AppEvents._();

  static const _dedupeWindow = Duration(seconds: 4);

  final Map<String, ({String signature, DateTime at})> _recent = {};

  /// The app is on screen (null: before the first lifecycle callback, treated as in front).
  bool get inForeground => switch (WidgetsBinding.instance.lifecycleState) {
        null || AppLifecycleState.resumed => true,
        _ => false,
      };

  Future<void> emit(AppEvent e) async {
    if (e.suppressWhen?.call() ?? false) return;
    if (_isDuplicate(e)) return;

    if (inForeground) {
      InAppBanner.show(e);
      if (e.severity == AppEventSeverity.critical) await _system(e);
    } else if (!e.pushCovers) {
      await _system(e);
    }
  }

  /// Removes the event's system notification (the user has seen the result another way).
  Future<void> withdraw(String id) => AppNotifications.instance.cancel(id);

  Future<void> _system(AppEvent e) => AppNotifications.instance.showPush(
        title: e.title,
        body: e.body,
        channelId: e.channelId,
        tag: e.id,
        route: e.route,
      );

  bool _isDuplicate(AppEvent e) {
    final now = DateTime.now();
    final signature = '${e.title}|${e.body}';
    final last = _recent[e.id];
    if (last != null && last.signature == signature && now.difference(last.at) < _dedupeWindow) return true;
    _recent[e.id] = (signature: signature, at: now);
    if (_recent.length > 64) {
      _recent.removeWhere((_, v) => now.difference(v.at) > const Duration(minutes: 1));
    }
    return false;
  }
}
