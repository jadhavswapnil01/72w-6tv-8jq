import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/net/restore_hub.dart';
import '../../services/api_service.dart';
import '../../services/database_service.dart';
import '../chat/chat_service.dart';
import '../map/geofence_repository.dart';
import '../mesh/mesh_keys_sync.dart';
import '../tracking/live_share_controller.dart';
import 'zone_sync.dart';

enum GuardianStart { none, start }

/// Whether opening the app should turn protection on: once for each user who signs in
/// (after that, Stop is respected), and again when the system killed it while it was on.
GuardianStart guardianStartAction({
  required GuardianStatus status,
  required String? autoStartedFor,
  required String userId,
}) {
  if (autoStartedFor != userId) return GuardianStart.start;
  if (status.enabled && !status.running) return GuardianStart.start;
  return GuardianStart.none;
}

/// Cached geofence rows (see `DatabaseService.saveGeofence`) as zones for the offline
/// estimate. Rows without a real position are skipped (the map sync stores 0,0 when the
/// server sent none); a missing radius is 100 m, severity is clamped to 0..1 (missing: 0.5).
/// What is only good to know (`past`: over; `note`: tied to no place) is no danger zone.
List<DangerZone> dangerZonesFromRows(Iterable<Map<String, Object?>> rows) {
  final zones = <DangerZone>[];
  for (final row in rows) {
    if (row['category'] case 'past' || 'note') continue;
    final lat = (row['latitude'] as num?)?.toDouble();
    final lon = (row['longitude'] as num?)?.toDouble();
    if (lat == null || lon == null || (lat == 0 && lon == 0)) continue;
    final radius = (row['radius'] as num?)?.toDouble() ?? 0;
    final severity = (row['severity_score'] as num?)?.toDouble() ?? 0.5;
    zones.add(DangerZone(
      id: '${row['id']}',
      lat: lat,
      lon: lon,
      radiusM: radius > 0 ? radius : 100,
      severity: severity.clamp(0.0, 1.0),
    ));
  }
  return zones;
}

const _autoStartedForKey = 'guardian_auto_started_for';
StreamSubscription<void>? _zoneChanges;
Timer? _zoneDebounce;

/// Hands the signed-in session to the native core (which works without the UI), keeps its
/// danger zones in step with the geofence cache and turns protection on when
/// [guardianStartAction] says so.
Future<void> connectGuardian() async {
  final db = DatabaseService();
  final user = await db.getUserProfile();
  final token = await db.getValidAuthToken();
  final userId = user?.id;
  if (userId == null || token == null) return;
  await SaarthiCore.configure(CoreConfig(baseUrl: ApiService().baseUrl, authToken: token, userId: userId));
  unawaited(ChatService.instance.start(userId)); // group and direct chat, online or over Bluetooth
  unawaited(MeshKeysSync.instance.sync()); // the SOS mesh and chat need this user's keys and group members
  await syncDangerZones();
  unawaited(ZoneSync.maybeSyncNearUser()); // zones where the user IS, not only the itinerary's cities
  unawaited(GeofenceRepository.instance.syncAround()); // zones around the user, even if the map was never opened
  unawaited(LiveShareController.instance.restore()); // a share that was running when the app closed
  RestoreHub.instance
    ..register('mesh-keys', () => MeshKeysSync.instance.sync())
    ..register('danger-zones', syncDangerZones);
  _zoneChanges ??= db.geofenceChanges.listen((_) {
    _zoneDebounce?.cancel();
    _zoneDebounce = Timer(const Duration(seconds: 2), () => unawaited(syncDangerZones()));
  });

  final prefs = await SharedPreferences.getInstance();
  final status = await SaarthiCore.getStatus();
  final autoStarted = prefs.getString(_autoStartedForKey);
  final action = guardianStartAction(
    status: status,
    autoStartedFor: autoStarted,
    userId: userId,
  );
  if (action == GuardianStart.start) {
    // A new user starts with the SOS scanner on; a restart keeps the user's choice.
    await SaarthiCore.startGuardian(scanner: autoStarted != userId || status.scannerEnabled);
    await prefs.setString(_autoStartedForKey, userId);
  }
  debugPrint('[guardian] connected: ${action.name} (enabled ${status.enabled}, running ${status.running})');
}

/// After permissions change: protection that is on starts again with what is now allowed
/// (foreground service types, cell and activity watchers), keeping the scanner choice.
Future<void> reapplyGuardian() async {
  try {
    final status = await SaarthiCore.getStatus();
    if (status.enabled) await SaarthiCore.startGuardian(scanner: status.scannerEnabled);
  } catch (e) {
    debugPrint('[guardian] reapply failed: $e');
  }
}

/// Pushes the cached, unexpired geofences to the core for the offline estimate.
Future<void> syncDangerZones() async {
  try {
    final rows = await DatabaseService().getAllGeofences();
    await SaarthiCore.setDangerZones(dangerZonesFromRows(rows));
  } catch (e) {
    debugPrint('[guardian] danger zones not synced: $e');
  }
}

/// Sign-out: protection stops and the core forgets the user (token, score, last place).
Future<void> disconnectGuardian() async {
  RestoreHub.instance
    ..unregister('mesh-keys')
    ..unregister('danger-zones');
  await _zoneChanges?.cancel();
  _zoneChanges = null;
  _zoneDebounce?.cancel();
  try {
    await LiveShareController.instance.stop(); // do not keep sharing a signed-out user's location
    await SaarthiCore.stopGuardian();
    await ChatService.instance.stop();
    await MeshKeysSync.instance.clear();
    await SaarthiCore.configure(CoreConfig(baseUrl: ApiService().baseUrl, authToken: '', userId: ''));
  } catch (e) {
    debugPrint('[guardian] disconnect failed: $e');
  }
  final prefs = await SharedPreferences.getInstance();
  await prefs.remove(_autoStartedForKey);
}
