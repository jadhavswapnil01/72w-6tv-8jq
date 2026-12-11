// lib/features/groups/group_details.dart
import 'package:tourist_safety/models/group_model.dart';

/// The group's raw `settings` map (description, expiry and whatever else the server keeps).
///
/// STOPGAP: GroupModel does not expose `settings` in a way this file can rely on without seeing
/// group_model.dart, so it is read dynamically and falls back to an empty map. Once GroupModel
/// has a real `Map<String, dynamic> settings` (and `description`, `expiresAt`), delete this.
Map<String, dynamic> settingsOf(GroupModel group) {
  try {
    final s = (group as dynamic).settings;
    if (s is Map) return Map<String, dynamic>.from(s);
  } catch (_) {
    // No such field: use the empty map.
  }
  return const {};
}

/// The group's description, or null when there is none.
String? descriptionIn(Map<String, dynamic> settings) {
  final d = settings['description'];
  return d is String && d.trim().isNotEmpty ? d.trim() : null;
}

/// When the group ends (`settings.expires_at`, ms since epoch), or null for a group that does not.
DateTime? expiryIn(Map<String, dynamic> settings) {
  final e = settings['expires_at'];
  return e is num && e > 0 ? DateTime.fromMillisecondsSinceEpoch(e.toInt()) : null;
}
