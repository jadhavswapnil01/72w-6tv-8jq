import 'dart:async';

import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:saarthi_core/saarthi_core.dart';

import '../../core/net/connectivity_service.dart';
import '../../core/net/resync_bus.dart';
import '../../services/api_service.dart';
import '../mesh/mesh_radio_status.dart';

/// A position for the SOS. [accuracyM] null when unknown.
typedef SosFix = ({double lat, double lon, double? accuracyM});

/// The server's alert, and the live session its position updates go to (null if it made none).
typedef SosOnline = ({int alertId, String? liveSessionId});

enum SosPhase { idle, sending, active }

@immutable
class SosState {
  const SosState({
    this.phase = SosPhase.idle,
    this.kind = SosKind.general,
    this.sentAt,
    this.at,
    this.online = false,
    this.mesh = false,
    this.relay = SosRelay.unknown,
    this.note,
  });

  final SosPhase phase;
  final SosKind kind;
  final DateTime? sentAt;

  /// The last position sent.
  final SosFix? at;

  /// Saarthi's server has the alert (authorities and groups are told).
  final bool online;

  /// The SOS was handed to the Bluetooth mesh. Not proof that anyone can hear it: see [relay].
  final bool mesh;

  /// What the radios say about the mesh SOS: on the air, still starting, or why it is not.
  final SosRelay relay;

  /// What is wrong, in plain words; null when all is well.
  final String? note;

  /// Phones nearby can really hear the SOS right now.
  bool get relaying => mesh && relay == SosRelay.ok;
}

/// The user's own SOS (design D7): out over Bluetooth at once from the last known position,
/// to the server as soon as it can be reached, then a GPS fix every 20 s while it lasts.
/// Cancelling needs no confirmation for the first 60 s.
class SosController extends ValueNotifier<SosState> {
  SosController({
    required this._lastKnown,
    required this._gps,
    required this._battery,
    required this._sendOnline,
    required this._updateOnline,
    required this._revokeOnline,
    required this._meshTrigger,
    required this._meshUpdate,
    required this._meshCancel,
    required this._meshState,
    Future<({int alertId, String? liveSessionId, DateTime sentAt})?> Function()? activeOnline,
    required Stream<MeshInfo> meshEvents,
    DateTime Function()? now,
    bool Function()? serverUsable,
    this.updateEvery = const Duration(seconds: 20),
    this.undoWindow = const Duration(seconds: 60),
  })  : _activeOnline = activeOnline,
        _now = now ?? DateTime.now,
        _serverUsable = serverUsable ?? (() => ConnectivityService.instance.current.serverUsable),
        super(const SosState()) {
    _events = meshEvents.listen(_onMesh);
    _resync = ResyncBus.instance.stream.listen((_) {
      final at = value.at;
      if (active && !value.online && at != null) unawaited(_online(at));
    });
  }

  /// Whether the server can be reached now (spec: online the server goes first, offline the mesh).
  final bool Function() _serverUsable;
  final Future<SosFix?> Function() _lastKnown;
  final Future<SosFix?> Function() _gps;
  final Future<int> Function() _battery;
  /// [meshSid]: the same SOS's mesh session, so the server links its alert to it.
  /// Posts the SOS; [groups] are groups to alert whatever their auto-share setting.
  final Future<SosOnline> Function(SosFix at, SosKind kind, String? meshSid, Set<String> groups) _sendOnline;
  final Future<void> Function(String liveSessionId, SosFix at, int batteryPct) _updateOnline;
  final Future<void> Function(int alertId) _revokeOnline;
  final Future<String> Function(SosKind kind, double lat, double lon, int batteryPct) _meshTrigger;
  final Future<bool> Function(double lat, double lon, int batteryPct) _meshUpdate;
  final Future<bool> Function() _meshCancel;
  final Future<MeshInfo> Function() _meshState;
  final Future<({int alertId, String? liveSessionId, DateTime sentAt})?> Function()? _activeOnline;
  final DateTime Function() _now;
  final Duration updateEvery;
  final Duration undoWindow;

  late final StreamSubscription<MeshInfo> _events;
  late final StreamSubscription<int> _resync;
  Timer? _timer;
  int? _alertId;
  String? _liveSessionId;
  String? _meshSid;

  /// Groups this SOS was sent from (their page's Group SOS), alerted even with auto-share off.
  Set<String> _groups = const {};
  bool _meshUnavailable = false;
  bool _ticking = false;
  Timer? _relayTimer;
  DateTime? _meshAt;

  /// After the mesh SOS is started, the radios get this long to come up before it counts as a problem.
  static const relayGrace = Duration(seconds: 10);

  /// After the undo window, cancelling asks first.
  bool get needsConfirmation {
    final sent = value.sentAt;
    return sent != null && _now().difference(sent) >= undoWindow;
  }

  bool get active => value.phase != SosPhase.idle;

  Future<void> trigger(SosKind kind, {Set<String> groups = const {}}) async {
    if (active) return;
    _groups = Set.unmodifiable(groups);
    _meshUnavailable = false;
    _alertId = null;
    _liveSessionId = null;
    _meshSid = null;
    value = SosState(phase: SosPhase.sending, kind: kind, sentAt: _now());
    final estimate = await _quietly(_lastKnown);
    if (estimate != null) await _goOut(estimate);
    final fix = await _quietly(_gps);
    if (fix != null) await _moved(fix);
    if (!active) return; // cancelled meanwhile
    _set(phase: SosPhase.active);
    _timer = Timer.periodic(updateEvery, (_) => unawaited(_tick()));
  }

  /// Picks up an SOS that was running when the app was closed: the mesh's own session first,
  /// else an alert the server still has open.
  Future<void> restore() async {
    if (active) return;
    final info = await _quietly(_meshState);
    final own = info?.sessions
        .where((s) => s.own && (s.state == MeshSessionState.active || s.state == MeshSessionState.acked))
        .firstOrNull;
    if (own != null) {
      _meshSid = own.sid;
      final lat = own.lat;
      final lon = own.lon;
      _resume(SosState(
        phase: SosPhase.active,
        kind: SosKind.fromCode(own.kind),
        sentAt: DateTime.fromMillisecondsSinceEpoch(own.sentAtMs),
        at: lat == null || lon == null ? null : (lat: lat, lon: lon, accuracyM: null),
        mesh: true,
      ));
      return;
    }
    final activeOnline = _activeOnline;
    if (activeOnline == null) return;
    final server = await _quietly(activeOnline);
    if (server == null || active) return;
    _alertId = server.alertId;
    _liveSessionId = server.liveSessionId;
    _resume(SosState(phase: SosPhase.active, sentAt: server.sentAt, online: true));
  }

  void _resume(SosState state) {
    if (active) return;
    _meshUnavailable = false;
    value = state;
    _timer = Timer.periodic(updateEvery, (_) => unawaited(_tick()));
    if (state.mesh) unawaited(_checkRelay());
  }

  /// Stops the SOS everywhere: nearby phones get the proof it is over, the server alert is revoked.
  Future<void> cancel() async {
    if (!active) return;
    final alertId = _alertId;
    _stop();
    await _quietly(_meshCancel);
    if (alertId != null) await _quietly(() => _revokeOnline(alertId));
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
    _relayTimer?.cancel();
    _relayTimer = null;
    _meshAt = null;
    _alertId = null;
    _liveSessionId = null;
    _meshSid = null;
    _groups = const {};
    value = const SosState();
  }

  /// Cancelled outside the app (the notification's "I'm safe"): finish the job here. Every mesh event also tells the radio state.
  void _onMesh(MeshInfo info) {
    if (!active) return;
    _applyRelay(info);
    final own = info.sessions.where((s) => s.own).toList();
    final live = own.any((s) => s.state == MeshSessionState.active || s.state == MeshSessionState.acked);
    final cancelled = own.any((s) => s.state == MeshSessionState.cancelled || s.state == MeshSessionState.cancelAcked);
    if (live || !cancelled) return;
    final alertId = _alertId;
    _stop();
    if (alertId != null) unawaited(_quietly(() => _revokeOnline(alertId)));
  }

  Future<void> _checkRelay() async {
    final info = await _quietly(_meshState);
    if (info != null) _applyRelay(info);
  }

  void _applyRelay(MeshInfo info) {
    if (!active || !value.mesh) return;
    final at = _meshAt;
    final grace = at != null && _now().difference(at) < relayGrace;
    final relay = sosRelayOf(info, justStarted: grace);
    if (relay != value.relay) _set(relay: relay);
  }

  Future<void> _tick() async {
    if (_ticking || !active) return;
    _ticking = true;
    try {
      unawaited(_checkRelay()); // a Bluetooth or permission change must not stay hidden
      final fix = await _quietly(_gps);
      if (fix != null) await _moved(fix);
    } finally {
      _ticking = false;
    }
  }

  /// A new position: the first one sends the SOS, later ones update it.
  Future<void> _moved(SosFix fix) async {
    if (!active) return;
    if (!value.mesh && !_meshUnavailable) {
      await _goOut(fix);
      return;
    }
    _set(at: fix);
    final battery = await _batteryPct();
    if (value.mesh) await _quietly(() => _meshUpdate(fix.lat, fix.lon, battery));
    await _toServer(fix, battery);
  }

  /// Posts the SOS if the server does not have it yet, else moves its live position.
  Future<void> _toServer(SosFix at, int battery) async {
    if (!value.online) {
      await _online(at);
      return;
    }
    final session = _liveSessionId;
    if (session != null) await _quietly(() => _updateOnline(session, at, battery));
  }

  Future<void> _goOut(SosFix at) async {
    if (!active) return;
    _set(at: at);
    final battery = await _batteryPct();
    var serverFirst = false;
    if (_serverUsable() && !value.online) {
      serverFirst = true;
      // Online: the server first, the quickest way to everyone; then the mesh is armed behind it (native
      // gating keeps an armed SOS silent on the air while the phone is online).
      await _toServer(at, battery);
      if (!active) return;
      if (value.online) _set(phase: SosPhase.active);
    }
    if (!value.mesh && !_meshUnavailable) {
      try {
        _meshSid = await _meshTrigger(value.kind, at.lat, at.lon, battery);
        _meshAt = _now();
        _set(mesh: true, relay: SosRelay.starting);
        _relayTimer?.cancel();
        _relayTimer = Timer(relayGrace + const Duration(seconds: 1), () => unawaited(_checkRelay()));
        unawaited(_checkRelay());
      } on MeshNotReadyException {
        _meshUnavailable = true;
      } catch (e) {
        // No mesh identity yet, Bluetooth off: the online path still carries the SOS.
        debugPrint('[sos] mesh trigger failed: $e');
      }
    }
    if (serverFirst && value.online) return; // it reached the server just now
    if (value.mesh) {
      // Mesh is already out: move to active right away and let the server call finish in the background.
      _set(phase: SosPhase.active);
      unawaited(_toServer(at, battery));
    } else {
      await _toServer(at, battery);
    }
  }

  Future<void> _online(SosFix at) async {
    try {
      final r = await _sendOnline(at, value.kind, _meshSid, _groups);
      _alertId = r.alertId;
      _liveSessionId = r.liveSessionId;
      if (active) _set(online: true);
    } catch (e) {
      debugPrint('[sos] server not reached: $e');
      _set();
    }
  }

  Future<int> _batteryPct() async => (await _quietly(_battery)) ?? 50;

  void _set({SosPhase? phase, SosFix? at, bool? online, bool? mesh, SosRelay? relay}) {
    if (!active) return;
    final v = value;
    final next = SosState(
      phase: phase ?? v.phase,
      kind: v.kind,
      sentAt: v.sentAt,
      at: at ?? v.at,
      online: online ?? v.online,
      mesh: mesh ?? v.mesh,
      relay: relay ?? v.relay,
    );
    value = SosState(
      phase: next.phase,
      kind: next.kind,
      sentAt: next.sentAt,
      at: next.at,
      online: next.online,
      mesh: next.mesh,
      relay: next.relay,
      note: _noteFor(next),
    );
  }

  static String? _noteFor(SosState s) {
    if (s.at == null) return 'Finding your location. Turn on location if it is off.';
    final problem = s.mesh ? sosRelayProblem(s.relay) : null;
    if (!s.online && s.mesh) {
      return problem == null
          ? 'No internet. Phones nearby will pass your SOS on.'
          : 'No internet. $problem. Call 112.';
    }
    if (problem != null) return '$problem.';
    if (!s.online && s.phase == SosPhase.active) return 'Could not send your SOS. Call 112.';
    return null;
  }

  static Future<T?> _quietly<T>(Future<T> Function() f) async {
    try {
      return await f();
    } catch (e) {
      debugPrint('[sos] $e');
      return null;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _relayTimer?.cancel();
    unawaited(_resync.cancel());
    unawaited(_events.cancel());
    super.dispose();
  }

  /// The app's controller: guardian estimate, GPS (allowed during an own SOS), the server and the mesh.
  static final SosController instance = SosController(
    lastKnown: () async {
      final e = await SaarthiCore.getLastEstimate();
      return e == null ? null : (lat: e.lat, lon: e.lon, accuracyM: e.accuracyM);
    },
    gps: _gpsFix,
    battery: () => Battery().batteryLevel,
    sendOnline: (at, kind, meshSid, groups) async {
      final r = await ApiService().triggerSOS(
        latitude: at.lat,
        longitude: at.lon,
        meshSid: meshSid,
        groupIds: groups.toList(),
        additionalInfo: kind == SosKind.general ? 'SOS from Saarthi' : '${kind.label} (SOS from Saarthi)',
      );
      return (alertId: (r['alert_id'] as num).toInt(), liveSessionId: r['live_session_id'] as String?);
    },
    updateOnline: (session, at, battery) => ApiService()
        .updateLocation(sessionId: session, lat: at.lat, lon: at.lon, accuracy: at.accuracyM, batteryLevel: battery),
    revokeOnline: (id) => ApiService().revokeSOS(id),
    meshTrigger: (kind, lat, lon, battery) => SaarthiCore.triggerSos(kind, lat: lat, lon: lon, batteryPct: battery),
    meshUpdate: (lat, lon, battery) => SaarthiCore.updateSosLocation(lat: lat, lon: lon, batteryPct: battery),
    meshCancel: SaarthiCore.cancelSos,
    meshState: SaarthiCore.getMeshState,
    activeOnline: () async {
      final r = await ApiService().checkActiveSOS();
      final alert = r['alert'];
      if (r['has_active_sos'] != true || alert is! Map) return null;
      final id = alert['alert_id'];
      if (id is! num) return null;
      final created = alert['created_at'];
      final live = alert['live_session'];
      return (
        alertId: id.toInt(),
        liveSessionId: live is Map ? live['session_id'] as String? : null,
        sentAt: created is num ? DateTime.fromMillisecondsSinceEpoch(created.toInt()) : DateTime.now(),
      );
    },
    meshEvents: SaarthiCore.events.where((e) => e.mesh != null).map((e) => e.mesh!),
  );

  static Future<SosFix?> _gpsFix() async {
    if (!await Geolocator.isLocationServiceEnabled()) return null;
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
    if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) return null;
    final p = await Geolocator.getCurrentPosition(
      locationSettings: AndroidSettings(accuracy: LocationAccuracy.high, timeLimit: const Duration(seconds: 10)),
    );
    return (lat: p.latitude, lon: p.longitude, accuracyM: p.accuracy);
  }
}
