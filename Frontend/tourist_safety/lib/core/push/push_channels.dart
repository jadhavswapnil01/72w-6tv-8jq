/// Android notification channels (design D6). Ids match the backend's `CHANNEL_FOR_TYPE`
/// (server/notifications.py), so pushes delivered while the app is closed land in them.
///
/// `saarthi_sos` and `saarthi_chat` are ALSO created natively (SosChannel.kt,
/// ChatInboxNotifier.kt in saarthi_core). Keep their name, description and importance
/// identical in both places: Android keeps whichever definition was created first.
enum ChannelImportance { low, normal, high, max }

class PushChannel {
  const PushChannel(this.id, this.name, this.description, this.importance, {this.alarm = false, this.badge = true});

  final String id;
  final String name;
  final String description;
  final ChannelImportance importance;

  /// Plays the alarm sound with alarm audio attributes and vibrates (SOS).
  final bool alarm;
  final bool badge;
}

abstract final class PushChannels {
  static const guardian = 'saarthi_guardian';
  static const sos = 'saarthi_sos';
  static const alerts = 'saarthi_alerts';
  static const chat = 'saarthi_chat';
  static const downloads = 'saarthi_downloads';
  static const assistant = 'saarthi_assistant';
  static const general = 'saarthi_general';
  static const trip = 'saarthi_trip';

  static const all = <PushChannel>[
    // `high` (Android's IMPORTANCE_HIGH) on purpose: the native SosChannel uses the same value.
    PushChannel(sos, 'SOS alerts', 'Someone in your group or nearby needs help', ChannelImportance.high, alarm: true),
    PushChannel(alerts, 'Safety alerts', 'Area warnings, SOS updates and meeting points', ChannelImportance.high),
    PushChannel(chat, 'Messages', 'Group and direct messages', ChannelImportance.high),
    PushChannel(assistant, 'Assistant answers', 'Saarthi replies and work that finish while you are away', ChannelImportance.normal),
    PushChannel(downloads, 'Downloads', 'Offline models and guides: ready or failed', ChannelImportance.normal, badge: false),
    PushChannel(trip, 'Trip questions', 'Changes Saarthi suggests to your plan, and the ones it made', ChannelImportance.normal),
    PushChannel(general, 'General', 'Other updates from Saarthi', ChannelImportance.normal),
    PushChannel(guardian, 'Safety guardian', 'Ongoing safety score and SOS scanner', ChannelImportance.low, badge: false),
  ];

  static final Set<String> _ids = {for (final c in all) c.id};

  static String forType(String? type) => switch (type) {
        'group_sos' || 'mesh_sos' || 'checkin_alert' => sos,
        'sos_resolved' || 'rendezvous' || 'geofence_alert' || 'authority_alert' || 'zone_alert' ||
        'live_share' || 'checkin_due' || 'checkin_missed' || 'checkin_safe' || 'ride_shared' || 'sos_desk' =>
          alerts,
        'chat' => chat,
        'decision' || 'decision_done' || 'question' => trip,
        'job_done' => assistant,
        _ => general,
      };

  /// Channel for a push: the Android channel id it carries when that is one of ours,
  /// otherwise the channel for its `data.type`.
  static String resolve({required String? androidChannelId, required String? type}) =>
      androidChannelId != null && _ids.contains(androidChannelId) ? androidChannelId : forType(type);
}
