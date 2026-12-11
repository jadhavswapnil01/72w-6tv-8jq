import 'package:flutter/foundation.dart';

/// What produced an event (picks the banner icon; useful for later filtering/inbox).
enum AppEventKind { download, assistant, safety, sos, chat, system }

/// How loud an event is. [critical] also posts a system notification while the app is open
/// (so the channel's sound/vibration is heard), not only the banner.
enum AppEventSeverity { info, success, warning, critical }

/// One thing the user should hear about: a download finished, an answer arrived, a danger
/// zone appeared... Emit it through `AppEvents.instance.emit` and the pipeline decides how:
/// in-app banner while the app is in front, system notification otherwise.
@immutable
class AppEvent {
  const AppEvent({
    required this.id,
    required this.kind,
    required this.title,
    required this.channelId,
    this.body,
    this.route,
    this.severity = AppEventSeverity.info,
    this.pushCovers = false,
    this.suppressWhen,
  });

  /// Stable key. Used as the Android notification tag (a newer event with the same id replaces
  /// the older one) and to drop duplicates that arrive within a few seconds.
  final String id;
  final AppEventKind kind;
  final String title;
  final String? body;

  /// One of `PushChannels.*` (decides sound, importance and the user's per-channel switch).
  final String channelId;

  /// An app route (`/groups/g1`) or a registered dispatcher action id (`assistant:open`).
  /// Opened when the banner or the system notification is tapped.
  final String? route;
  final AppEventSeverity severity;

  /// True when something else already notifies the user while the app is NOT in front
  /// (a server push, the downloader's own notification). The pipeline then shows only the
  /// in-app banner and never a second system notification.
  final bool pushCovers;

  /// Return true to drop the event (the user is already looking at the result).
  final bool Function()? suppressWhen;
}
