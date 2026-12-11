// lib/features/tracking/live_share_controller.dart
//
// Owns "I am sharing my live location": the server session, the position stream and the uploads.
// It does NOT depend on any screen, so closing the live map keeps sharing (until Stop, the timer,
// or the 12 h cap). The session is saved in the local DB and restored at app start.
//
// The fixes and uploads run in the Saarthi core service (spec §5.7): sharing survives the app being
// swiped away, and the always-on notification says who sees it and offers Stop sharing.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:saarthi_core/saarthi_core.dart';

import '../../core/location/location_service.dart';
import '../../models/group_model.dart';
import '../../services/api_service.dart';
import '../../services/database_service.dart';

class LiveShareException implements Exception {
  LiveShareException(this.message);
  final String message;
  @override
  String toString() => message;
}

@immutable
class LiveShareState {
  const LiveShareState({
    this.sessionId,
    this.groupIds = const {},
    this.withAuthorities = false,
    this.fix,
    this.sent = 0,
    this.failures = 0,
    this.lastSentAt,
    this.endsAt,
    this.starting = false,
    this.approximateOnly = false,
  });

  final String? sessionId;
  final Set<String> groupIds;
  final bool withAuthorities;
  final LocationFix? fix;
  final int sent;
  final int failures; // consecutive upload failures
  final DateTime? lastSentAt;
  final DateTime? endsAt;
  final bool starting;
  final bool approximateOnly;

  bool get active => sessionId != null;

  LiveShareState copyWith({
    LocationFix? fix,
    int? sent,
    int? failures,
    DateTime? lastSentAt,
    bool? starting,
  }) =>
      LiveShareState(
        sessionId: sessionId,
        groupIds: groupIds,
        withAuthorities: withAuthorities,
        fix: fix ?? this.fix,
        sent: sent ?? this.sent,
        failures: failures ?? this.failures,
        lastSentAt: lastSentAt ?? this.lastSentAt,
        endsAt: endsAt,
        starting: starting ?? this.starting,
        approximateOnly: approximateOnly,
      );
}

class LiveShareController extends ValueNotifier<LiveShareState> {
  LiveShareController._() : super(const LiveShareState());
  static final LiveShareController instance = LiveShareController._();

  static const _maxSession = Duration(hours: 12);
  static const _keepSamples = 1500;

  final _api = ApiService();
  final _db = DatabaseService();
  final _loc = LocationService.instance;

  StreamSubscription<CoreEvent>? _sub;
  Timer? _endTimer;
  int _uploadsSincePrune = 0;

  bool isSharingWith(String groupId) => value.active && value.groupIds.contains(groupId);

  // ---------------------------------------------------------------- start

  Future<void> start({required String groupId, bool withAuthorities = false, Duration? duration}) async {
    if (value.starting) return;
    value = value.copyWith(starting: true);
    try {
      final grant = await _loc.grant(request: true);
      if (grant != LocationGrant.precise && grant != LocationGrant.approximate) {
        throw LiveShareException(switch (grant) {
          LocationGrant.serviceOff => 'Turn on location (GPS) to share your live location.',
          LocationGrant.deniedForever => 'Location permission is off. Turn it on for Saarthi in Settings.',
          _ => 'Location permission is needed to share your live location.',
        });
      }
      await _loc.refreshPower();
      final profile = _loc.profileFor(LocationNeed.liveShare);

      // One session at a time: a running one is replaced by one that covers both groups.
      final groups = {...value.groupIds, groupId};
      final auth = withAuthorities || value.withAuthorities;
      if (value.active) await stop();

      final ends = DateTime.now().add(duration ?? _maxSession);
      final response = await _api.startLiveSession(
        endsAt: ends,
        samplingRateSeconds: profile.interval.inSeconds,
        sharedWith: {
          'authorities': auth ? <String>['POLICE'] : <String>[],
          'groups': groups.toList(),
        },
      );
      final id = response['live_session_id'];
      if (response['success'] != true || id is! String) {
        throw LiveShareException('Could not start sharing your location. Try again.');
      }
      final me = await _db.getUserProfile();
      await _db.saveLiveSession(LiveSessionModel(
        sessionId: id,
        touristId: me?.id ?? '',
        samplingRateSeconds: profile.interval.inSeconds,
        sharedWith: {
          'authorities': auth ? ['POLICE'] : <String>[],
          'groups': groups.toList(),
          'ends_at': ends.millisecondsSinceEpoch, // local only
        },
        status: 'ACTIVE',
        startTs: DateTime.now().millisecondsSinceEpoch,
      ));
      value = LiveShareState(
        sessionId: id,
        groupIds: groups,
        withAuthorities: auth,
        endsAt: ends,
        approximateOnly: grant == LocationGrant.approximate,
      );
      await _begin();
    } on ApiException catch (e) {
      value = const LiveShareState();
      throw LiveShareException(e.message);
    } on LiveShareException {
      value = value.active ? value.copyWith(starting: false) : const LiveShareState();
      rethrow;
    } catch (e) {
      value = const LiveShareState();
      debugPrint('[live] start failed: $e');
      throw LiveShareException('Could not start sharing your location. Check your connection.');
    }
  }

  /// App start: pick up a session that was running when the app was closed.
  Future<void> restore() async {
    if (value.active) return;
    try {
      final me = await _db.getUserProfile();
      if (me?.id == null) return;
      final s = await _db.getActiveLiveSession(me!.id!);
      if (s == null) return;
      final ends = (s.sharedWith['ends_at'] as num?)?.toInt();
      final endsAt = ends != null
          ? DateTime.fromMillisecondsSinceEpoch(ends)
          : DateTime.fromMillisecondsSinceEpoch(s.startTs).add(_maxSession);
      if (endsAt.isBefore(DateTime.now())) {
        await _stopOnServer(s.sessionId);
        await _db.endLiveSession(s.sessionId);
        return;
      }
      value = LiveShareState(
        sessionId: s.sessionId,
        groupIds: {for (final g in (s.sharedWith['groups'] as List? ?? const [])) g.toString()},
        withAuthorities: (s.sharedWith['authorities'] as List? ?? const []).isNotEmpty,
        endsAt: endsAt,
      );
      await _begin();
    } catch (e) {
      debugPrint('[live] restore failed: $e');
    }
  }

  Future<void> _begin() async {
    final id = value.sessionId;
    if (id == null) return;
    await _sub?.cancel();
    _sub = SaarthiCore.events.listen(_onCore, onError: (Object e) => debugPrint('[live] core events: $e'));
    final running = await SaarthiCore.liveShare();
    if (running?.sessionId != id) {
      await _loc.refreshPower();
      final ends = value.endsAt ?? DateTime.now().add(_maxSession);
      await SaarthiCore.startLiveShare(LiveShareSpec(
        sessionId: id,
        label: await _label(),
        endsAtMs: ends.millisecondsSinceEpoch,
        intervalMs: _loc.profileFor(LocationNeed.liveShare).interval.inMilliseconds,
      ));
    }
    _endTimer?.cancel();
    final left = value.endsAt?.difference(DateTime.now());
    if (left != null) _endTimer = Timer(left.isNegative ? Duration.zero : left, () => unawaited(stop()));
  }

  /// "Trek group", "Trek and Goa trip", or "your groups": what the notification says.
  Future<String> _label() async {
    final names = <String>[];
    for (final g in value.groupIds) {
      try {
        final name = (await _db.getGroupById(g))?.name;
        if (name != null && name.trim().isNotEmpty) names.add(name.trim());
      } catch (_) {}
    }
    final who = switch (names.length) {
      0 => value.groupIds.length > 1 ? 'your groups' : 'your group',
      1 => names.first,
      2 => '${names[0]} and ${names[1]}',
      _ => '${names[0]} and ${names.length - 1} more',
    };
    return value.withAuthorities ? '$who and police' : who;
  }

  // ----------------------------------------------------------------- core

  /// The core uploads; the app mirrors what it reports, and keeps a local history of sent fixes.
  void _onCore(CoreEvent e) {
    if (!value.active) return;
    switch (e.type) {
      case CoreEventType.estimate when e.estimate?.source == EstimateSource.gps:
        final x = e.estimate!;
        value = value.copyWith(
          fix: LocationFix(lat: x.lat, lon: x.lon, accuracyM: x.accuracyM, at: DateTime.fromMillisecondsSinceEpoch(x.atMs)),
        );
      case CoreEventType.liveShare when e.message == 'sent':
        value = value.copyWith(sent: value.sent + 1, failures: 0, lastSentAt: DateTime.now());
        unawaited(_remember(value.fix));
      case CoreEventType.liveShare when e.message == 'failed':
        value = value.copyWith(failures: value.failures + 1);
      case CoreEventType.liveShare when e.message == 'ended':
        unawaited(_finishLocally()); // time up, Stop sharing in the notification, or the server ended it
      default:
        break;
    }
  }

  Future<void> _remember(LocationFix? fix) async {
    final id = value.sessionId;
    if (fix == null || id == null) return;
    try {
      final me = await _db.getUserProfile();
      await _db.saveLocationSample(
        sessionId: id,
        touristId: me?.id ?? '',
        timestamp: fix.at.millisecondsSinceEpoch,
        lat: fix.lat,
        lon: fix.lon,
        accuracy: fix.accuracyM,
      );
      if (++_uploadsSincePrune >= 100) {
        _uploadsSincePrune = 0;
        await _db.pruneLocationSamples(maxRowsPerSession: _keepSamples);
      }
    } catch (_) {}
  }

  // ------------------------------------------------------------------ stop

  /// Stops sharing. Returns false when the server could not be told (it then ends the session by
  /// itself after its own timeout); sharing has stopped on this phone either way.
  Future<bool> stop() async {
    final id = value.sessionId;
    if (id == null) return true;
    await _teardown();
    final told = await _stopOnServer(id);
    try {
      await _db.endLiveSession(id);
    } catch (_) {}
    return told;
  }

  Future<void> _finishLocally() async {
    final id = value.sessionId;
    await _teardown();
    if (id != null) await _db.endLiveSession(id);
  }

  Future<void> _teardown() async {
    _endTimer?.cancel();
    _endTimer = null;
    await _sub?.cancel();
    _sub = null;
    value = const LiveShareState();
    try {
      await SaarthiCore.stopLiveShare();
    } catch (_) {}
  }

  Future<bool> _stopOnServer(String id) async {
    try {
      await _api.stopLiveSession(id);
      return true;
    } catch (e) {
      debugPrint('[live] server stop failed: $e');
      return false;
    }
  }
}
