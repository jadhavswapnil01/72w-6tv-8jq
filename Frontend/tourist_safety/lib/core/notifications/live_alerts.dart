import 'dart:async';

import '../../app/routes.dart';
import '../../app/shell/shell_tabs.dart';
import '../../services/sse_manager.dart';
import '../push/push_channels.dart';
import 'app_event.dart';
import 'app_events.dart';
import 'sos_alert_host.dart';

/// Turns the server's live events (danger zones, authority alerts, group SOS, medical results)
/// into app feedback on EVERY screen. Before this, only the Map screen reacted (a SnackBar) and
/// elsewhere the cache changed silently.
///
/// The server also sends FCM pushes for the same events. While the app is in front these
/// events are shown here (and FirebaseService skips the duplicate push); while it is not in
/// front the push is the notification, so events here use `pushCovers: true`.
class LiveAlerts {
  LiveAlerts._();
  static final LiveAlerts instance = LiveAlerts._();

  final List<StreamSubscription<Object?>> _subs = [];

  bool get active => _subs.isNotEmpty;

  void start() {
    if (_subs.isNotEmpty) return;
    final sse = SSEManager();
    GroupSosAlerts.instance.attach();
    _subs
      ..add(sse.geofenceStream.listen(_onZone))
      ..add(sse.authorityAlertStream.listen(_onAuthority))
      ..add(sse.groupSOSStream.listen(_onGroupSos))
      ..add(sse.medicalStream.listen(_onMedical));
  }

  Future<void> stop() async {
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    GroupSosAlerts.instance
      ..clear()
      ..detach();
  }

  static String? _s(Object? v) {
    final t = v?.toString().trim();
    return (t == null || t.isEmpty || t == 'null') ? null : t;
  }

  static String _clip(String s, [int max = 140]) => s.length <= max ? s : '${s.substring(0, max - 1).trimRight()}...';

  static double? _d(Object? v) => v is num ? v.toDouble() : double.tryParse(v?.toString() ?? '');

  void _onZone(Map<String, dynamic> m) {
    final title = _s(m['title']);
    if (title == null) return; // not a zone payload (e.g. a bare geofence_alert ping)
    final risk = _s(m['risk_level'])?.toUpperCase();
    final city = _s(m['city']);
    final why = _s(m['reasoning']) ?? _s(m['description']);
    final lead = [if (risk != null) '$risk risk', if (city != null) city].join(' - ');
    unawaited(AppEvents.instance.emit(AppEvent(
      id: 'zone-${_s(m['id']) ?? title}',
      kind: AppEventKind.safety,
      severity: risk == 'CRITICAL' ? AppEventSeverity.critical : AppEventSeverity.warning,
      title: 'Danger zone: $title',
      body: [if (lead.isNotEmpty) lead, if (why != null) _clip(why)].join('\n'),
      channelId: PushChannels.alerts,
      route: Routes.tabs[ShellTabs.map],
      pushCovers: true,
    )));
  }

  void _onAuthority(Map<String, dynamic> m) {
    final id = _s(m['alert_id']) ?? _s(m['id']);
    if (m['event'] == 'deleted') {
      if (id != null) unawaited(AppEvents.instance.withdraw('authority-$id'));
      return;
    }
    final title = _s(m['title']) ?? 'Safety alert';
    final severity = _s(m['severity'])?.toUpperCase();
    final city = _s(m['city']);
    unawaited(AppEvents.instance.emit(AppEvent(
      id: 'authority-${id ?? title}',
      kind: AppEventKind.safety,
      severity: severity == 'CRITICAL' || severity == 'HIGH' ? AppEventSeverity.critical : AppEventSeverity.warning,
      title: 'Authority alert: $title',
      body: [if (severity != null) '$severity severity', if (city != null) city].join(' - '),
      channelId: PushChannels.alerts,
      route: Routes.tabs[ShellTabs.map],
      pushCovers: true,
    )));
  }

  void _onGroupSos(Map<String, dynamic> m) {
    final name = _s(m['tourist_name']) ?? 'A group member';
    final key = _s(m['sos_id']) ?? _s(m['id']) ?? _s(m['tourist_id']) ?? name;
    GroupSosAlerts.instance.show(SosAlert(
      key: key,
      title: '$name needs help',
      body: _s(m['additional_info']),
      latitude: _d(m['latitude'] ?? m['lat']),
      longitude: _d(m['longitude'] ?? m['lng']),
      route: Routes.tabs[ShellTabs.groups],
    ));
  }

  void _onMedical(Map<String, dynamic> m) {
    unawaited(AppEvents.instance.emit(AppEvent(
      id: 'medical-${_s(m['id']) ?? _s(m['report_id']) ?? 'latest'}',
      kind: AppEventKind.system,
      severity: AppEventSeverity.success,
      title: 'Your medical result is ready',
      body: 'Open Saarthi to read it.',
      channelId: PushChannels.general,
    )));
  }
}
