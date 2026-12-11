// lib/services/sse_manager.dart
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;

import '../app/auth_state.dart';
import '../core/net/connectivity_service.dart';
import '../core/net/sse_client.dart';
import 'api_service.dart';
import '../features/people/group_photos.dart';
import 'database_service.dart';
import '../features/groups/group_repository.dart';
import '../features/mesh/mesh_keys_sync.dart';

/// Live updates from the server (geofences, authority alerts, group SOS, medical results),
/// on top of [SseClient]: offline-aware, backoff-limited, and paused one minute after the app
/// goes to the background (push notifications cover the background; the radio can sleep).
/// After any gap, [resyncStream] fires so screens reload what they may have missed.
class SSEManager {
  static final SSEManager _instance = SSEManager._internal();
  factory SSEManager() => _instance;
  SSEManager._internal();

  static const Duration backgroundGrace = Duration(seconds: 60);

  final DatabaseService _db = DatabaseService();

  final _geofenceController = StreamController<Map<String, dynamic>>.broadcast();
  final _authorityAlertController = StreamController<Map<String, dynamic>>.broadcast();
  final _groupSOSController = StreamController<Map<String, dynamic>>.broadcast();
  final _groupLocationController = StreamController<Map<String, dynamic>>.broadcast();
  final _medicalController = StreamController<Map<String, dynamic>>.broadcast();
  final _connectionStateController = StreamController<bool>.broadcast();
  final _statusController = StreamController<SseStatus>.broadcast();
  final _resyncController = StreamController<int>.broadcast();
  final _chatController = StreamController<Map<String, dynamic>>.broadcast();

  String? _baseUrl;
  String? _authToken;
  String? _touristId;
  String? _groupId;
  StreamSubscription<SseEvent>? _touristSub;
  StreamSubscription<SseEvent>? _groupSub;
  bool _isConnected = false;
  bool _everOpened = false;
  bool _pausedForBackground = false;
  int _unauthorizedStreak = 0;
  int _resyncCount = 0;
  Timer? _backgroundTimer;

  Stream<Map<String, dynamic>> get geofenceStream => _geofenceController.stream;
  Stream<Map<String, dynamic>> get authorityAlertStream => _authorityAlertController.stream;
  Stream<Map<String, dynamic>> get groupSOSStream => _groupSOSController.stream;
  Stream<Map<String, dynamic>> get groupLocationStream => _groupLocationController.stream;
  Stream<Map<String, dynamic>> get medicalStream => _medicalController.stream;
  Stream<bool> get connectionStateStream => _connectionStateController.stream;
  Stream<SseStatus> get statusStream => _statusController.stream;

  /// Fires (with a counter) when the stream reopens after a gap.
  Stream<int> get resyncStream => _resyncController.stream;

  /// `chat_message` and `chat_ai_status` events; the event name is under `event`, its data under `data`.
  Stream<Map<String, dynamic>> get chatStream => _chatController.stream;

  bool get isConnected => _isConnected;

  /// Starts live updates for the signed-in user (user and token from the local database).
  Future<void> start() async {
    final user = await _db.getUserProfile();
    final token = await _db.getValidAuthToken();
    if (user?.id == null || token == null) {
      debugPrint('[sse] not started: no signed-in user');
      return;
    }
    await connectTourist(baseUrl: ApiService().baseUrl, authToken: token, touristId: user!.id!);
  }

  Future<void> connectTourist({
    required String baseUrl,
    required String authToken,
    required String touristId,
  }) async {
    _baseUrl = baseUrl;
    _authToken = authToken;
    _touristId = touristId;
    if (_touristSub != null || _pausedForBackground) return;
    _openTourist();
  }

  void _openTourist() {
    _touristSub = SseClient()
        .connect(Uri.parse('$_baseUrl/stream/tourist'), headers: _headers, onStatus: _onTouristStatus)
        .listen(_handleTouristEvent);
  }

  Future<Map<String, String>> _headers() async {
    final token = await _db.getValidAuthToken() ?? _authToken;
    _authToken = token;
    return {'Authorization': 'Bearer $token', 'ngrok-skip-browser-warning': 'true'};
  }

  void _onTouristStatus(SseStatus status) {
    if (!_statusController.isClosed) _statusController.add(status);
    switch (status) {
      case SseStatus.open:
        ConnectivityService.instance.reportReachable();
        _unauthorizedStreak = 0;
        if (_everOpened) _resyncController.add(++_resyncCount);
        _everOpened = true;
        unawaited(_reconcileAlerts());
      case SseStatus.backingOff:
        unawaited(ConnectivityService.instance.reportUnreachable());
      case SseStatus.unauthorized:
        _touristSub = null;
        unawaited(_afterUnauthorized());
      case SseStatus.waitingForNetwork || SseStatus.connecting || SseStatus.closed:
        break;
    }
    _setConnected(status == SseStatus.open);
  }

  /// 401 on the stream: let the session check decide (a 401 there signs the user out);
  /// if the session is fine, try again later, at most twice until the app is reopened.
  Future<void> _afterUnauthorized() async {
    _unauthorizedStreak++;
    if (_unauthorizedStreak > 2) return;
    try {
      await ApiService().getCurrentUser().timeout(const Duration(seconds: 15));
    } catch (_) {}
    if (AuthState.instance.status != AuthStatus.signedIn) return;
    await Future<void>.delayed(Duration(seconds: 30 * _unauthorizedStreak));
    if (_touristSub == null && _touristId != null && !_pausedForBackground) _openTourist();
  }

    /// After any gap the stream may have missed `authority_alert_deleted`: drop zones that ended,
  /// and (when the server can list the alerts in force) any alert it no longer has.
  Future<void> _reconcileAlerts() async {
    try {
      await _db.clearExpiredGeofences();
      final startedAt = DateTime.now();
      final active = await ApiService().getActiveAuthorityAlertIds(); // null: endpoint missing
      if (active == null) return;
      final removed = await _db.reconcileAuthorityAlerts(active, fetchStartedAt: startedAt);
      if (removed > 0) _authorityAlertController.add({'event': 'reconciled', 'removed': removed});
    } catch (e) {
      debugPrint('[sse] alerts not reconciled: $e');
    }
  }

  void _setConnected(bool connected) {
    if (connected == _isConnected) return;
    _isConnected = connected;
    if (!_connectionStateController.isClosed) _connectionStateController.add(connected);
  }

  /// Called by the app on lifecycle changes.
  void onAppLifecycle(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _backgroundTimer?.cancel();
        _backgroundTimer = null;
        if (_pausedForBackground) {
          _pausedForBackground = false;
          _unauthorizedStreak = 0;
          if (_touristId != null && _touristSub == null) _openTourist();
          if (_groupId != null && _groupSub == null) _openGroup(_groupId!);
        }
      case AppLifecycleState.paused:
        _backgroundTimer ??= Timer(backgroundGrace, _pauseForBackground);
      case AppLifecycleState.inactive || AppLifecycleState.hidden || AppLifecycleState.detached:
        break;
    }
  }

  void _pauseForBackground() {
    _backgroundTimer = null;
    if (_touristSub == null && _groupSub == null) return;
    _pausedForBackground = true;
    _touristSub?.cancel();
    _touristSub = null;
    _groupSub?.cancel();
    _groupSub = null;
    _setConnected(false);
    debugPrint('[sse] paused in background');
  }

  /// Live locations and SOS for one group.
  Future<void> connectGroupStream({required String groupId}) async {
    if (_baseUrl == null) {
      debugPrint('[sse] group stream needs the tourist stream first');
      return;
    }
    if (_groupId == groupId && (_groupSub != null || _pausedForBackground)) return;
    await disconnectGroup();
    _groupId = groupId;
    if (!_pausedForBackground) _openGroup(groupId);
  }

  void _openGroup(String groupId) {
    _groupSub = SseClient()
        .connect(Uri.parse('$_baseUrl/stream/group/$groupId/locations'), headers: _headers)
        .listen(_handleGroupEvent);
  }

  Map<String, dynamic>? _decode(SseEvent e) {
    if (e.data.trim().isEmpty) return null;
    try {
      final parsed = jsonDecode(e.data);
      return parsed is Map<String, dynamic> ? parsed : <String, dynamic>{};
    } catch (err) {
      debugPrint('[sse] bad ${e.event} payload: $err');
      return null;
    }
  }

  void _handleTouristEvent(SseEvent e) {
    if (e.event == 'ping' || e.event == 'connected') return;
    final payload = _decode(e);
    if (payload == null) return;
    switch (e.event) {
      case 'new_geofence':
        unawaited(_handleNewGeofence(payload));
      case 'geofence_alert':
        _geofenceController.add(payload);
      case 'authority_alert_created':
        unawaited(_handleAuthorityAlert(payload));
      case 'authority_alert_deleted':
        unawaited(_handleAuthorityAlertDeleted(payload));
      case 'group_sos':
        _groupSOSController.add(payload);
      case 'medical_complete':
        _medicalController.add(payload);
      case 'chat_message' || 'chat_ai_status' || 'chat_receipt' || 'chat_typing':
        _chatController.add({'event': e.event, 'data': payload});
      case 'group_updated':
        // A photo change updates every avatar at once; any other change (members, settings,
        // removal, deletion) refreshes the groups, which also purges groups we are no longer in.
        if (payload['group_id'] case final String id when payload.containsKey('photo_version')) {
          GroupPhotos.instance.seen(id, (payload['photo_version'] as num?)?.toInt());
        } else {
          GroupRepository.instance.requestSync();
        }
        unawaited(MeshKeysSync.instance.sync());
      default:
        if (kDebugMode) debugPrint('[sse] unhandled event ${e.event}');
    }
  }

  /// The group stream names its events in the SSE `event:` field; data is the payload.
  void _handleGroupEvent(SseEvent e) {
    if (e.event == 'ping' || e.event == 'connected') return;
    final payload = _decode(e);
    if (payload == null) return;
    switch (e.event) {
      case 'sos_triggered':
        _groupSOSController.add(payload);
      case 'location_update':
        _groupLocationController.add(payload);
      case 'live_share_started' || 'live_share_ended':
        _groupLocationController.add({...payload, 'event': e.event}); // the live map adds or drops the member
      default:
        if (kDebugMode) debugPrint('[sse] group event ${e.event}');
    }
  }

  Future<void> _handleNewGeofence(Map<String, dynamic> data) async {
    try {
      await _db.saveGeofence(
        id: data['id'].toString(),
        title: data['title'],
        description: data['description'],
        latitude: (data['lat'] as num?)?.toDouble() ?? 0.0,
        longitude: (data['lng'] as num?)?.toDouble() ?? 0.0,
        radius: data['radius'] ?? 100,
        severityScore: (data['severity_score'] as num?)?.toDouble() ?? 0.0,
        riskLevel: data['risk_level'] ?? 'MEDIUM',
        category: data['category'] ?? 'unknown',
        city: data['city'],
        reasoning: data['reasoning'],
        createdAt: data['created_at'],
        expiresAt: data['expires_at'],
      );
      _geofenceController.add(data);
    } catch (e) {
      debugPrint('[sse] could not save geofence: $e');
    }
  }

  Future<void> _handleAuthorityAlert(Map<String, dynamic> data) async {
    try {
      await _db.saveGeofence(
        id: data['alert_id'].toString(),
        title: data['title'],
        description: 'Authority Alert',
        latitude: (data['lat'] as num?)?.toDouble() ?? 0.0,
        longitude: (data['lng'] as num?)?.toDouble() ?? 0.0,
        radius: data['radius'] ?? 100,
        severityScore: 0.8,
        riskLevel: data['severity'] ?? 'HIGH',
        category: 'authority_${(data['alert_type'] as String?)?.toLowerCase() ?? 'manual'}',
        city: data['city'],
        reasoning: 'Created by ${data['created_by']}',
        createdAt: data['created_at'].toString(),
        expiresAt: data['expires_at']?.toString(),
      );
      _authorityAlertController.add(data);
    } catch (e) {
      debugPrint('[sse] could not save authority alert: $e');
    }
  }

  Future<void> _handleAuthorityAlertDeleted(Map<String, dynamic> data) async {
    try {
      final alertId = data['alert_id'].toString();
      await _db.deleteGeofence(alertId);
      _authorityAlertController.add({'event': 'deleted', 'alert_id': alertId});
    } catch (e) {
      debugPrint('[sse] could not delete authority alert: $e');
    }
  }

  Future<void> disconnectGroup() async {
    await _groupSub?.cancel();
    _groupSub = null;
    _groupId = null;
  }

  /// Sign-out: close everything and forget the user.
  Future<void> disconnect() async {
    _backgroundTimer?.cancel();
    _backgroundTimer = null;
    await _touristSub?.cancel();
    _touristSub = null;
    await disconnectGroup();
    _touristId = null;
    _authToken = null;
    _everOpened = false;
    _pausedForBackground = false;
    _unauthorizedStreak = 0;
    _setConnected(false);
  }
}
