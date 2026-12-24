import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import '../features/home/now_card.dart';
import '../app/auth_state.dart';
import '../app/router.dart';
import '../core/jobs/background_jobs.dart';
import '../core/notifications/app_event.dart';
import '../core/notifications/app_events.dart';
import '../core/notifications/live_alerts.dart';
import '../core/notifications/sos_alert_host.dart';
import '../core/push/fcm_token_sync.dart';
import '../core/push/push_address.dart';
import '../core/push/push_channels.dart';
import '../core/storage/prefs_string_store.dart';
import '../features/chat/chat_push.dart';
import '../features/chat/chat_service.dart';
import '../features/decisions/decisions.dart';
import '../features/me/me_question_notes.dart';
import '../features/me/me_store.dart';
import '../features/safety/checkin.dart';
import '../features/chat/ui/chat_screen.dart';
import 'api_service.dart';
import 'sse_manager.dart';

/// Firebase Cloud Messaging for Saarthi: foreground display, tap routing and keeping the
/// backend's copy of this install's push address current. Firebase itself is initialised in main().
class FirebaseService {
  static final FirebaseService _instance = FirebaseService._internal();
  factory FirebaseService() => _instance;
  FirebaseService._internal();

  FcmTokenSync? _sync;
  bool _listening = false;

  FirebaseMessaging get _messaging => FirebaseMessaging.instance;

  /// Push address for the login / registration request.
  Future<String?> getFreshToken() async {
    try {
      return await PushAddress.instance.current();
    } catch (e) {
      debugPrint('[FCM] push address unavailable: $e');
      return null;
    }
  }

  /// The push address this device last stored, or null. No network call and no registration:
  /// sign-out uses it to tell the server which address to forget, just before unregistering.
  Future<String?> peekToken() async {
    try {
      return await PushAddress.instance.stored();
    } catch (_) {
      return null;
    }
  }

  /// After sign-in (post first frame, after content is on screen): foreground display, tap routing
  /// and token upload for [userId]. Does NOT ask for the notification permission: that is asked
  /// in context (protection setup, joining a group) via `askNotificationsInContext`.
  Future<void> startMessaging({required String userId}) async {
    if (!_listening) {
      _listening = true;
      FirebaseMessaging.onMessage.listen(_showForeground);
      FirebaseMessaging.onMessageOpenedApp.listen(_open);
      final initial = await _messaging.getInitialMessage();
      if (initial != null) _open(initial);
    }
    _sync ??= FcmTokenSync(
      getToken: PushAddress.instance.current,
      tokenRefresh: PushAddress.instance.changes,
      upload: ApiService().updateFcmToken,
      store: PrefsStringStore(),
    );
    await _sync!.start(userId);
  }

  /// On sign-out: stop uploading, forget the uploaded marker, and unregister this install.
  Future<void> stopMessaging() async {
    await _sync?.forget();
    try {
      await PushAddress.instance.revoke().timeout(const Duration(seconds: 8));
    } catch (e) {
      debugPrint('[FCM] unregister failed: $e');
    }
  }

  /// Push types the live (SSE) stream also delivers while it is running.
  static const _liveStreamTypes = {'group_sos', 'authority_alert', 'geofence_alert'};

  /// True when the same event reaches the user through a live stream that is running now,
  /// so showing the push as well would only duplicate it.
  bool _liveCovers(String? type) {
    // Chat: only when the chat session is really consuming the stream (not merely "SSE connected").
    if (type == 'chat') return ChatService.instance.isLive;
    return _liveStreamTypes.contains(type) && LiveAlerts.instance.active && SSEManager().isConnected;
  }

  void _showForeground(RemoteMessage message) {
    if (!AuthState.instance.isSignedIn) return;
    final n = message.notification;
    final data = message.data;
    final type = data['type'] as String?;
    final tag = n?.android?.tag ?? data['tag'] as String?;
    final title = n?.title ?? data['title'] as String?;
    final body = n?.body ?? data['body'] as String?;
    if ((title ?? '').isEmpty && (body ?? '').isEmpty) return;
    if (_liveCovers(type)) return;
    // The chat push is tagged with its conversation id: do not notify about the open conversation.
    if (type == 'chat' && tag != null && tag == ChatScreen.onScreen) return;
    // A chat push draws the app's own chat notification (the conversation's lines, the sender, Reply).
    if (type == 'chat' && ChatPush.messageOf(data) != null) {
      unawaited(ChatService.instance.notifyPush(data));
      return;
    }

    // A change Saarthi suggests (Yes / No) or made (Undo): Home's card and a notification with buttons.
    if (type == 'decision' || type == 'decision_done') {
      unawaited(Decisions.instance.onPush(data));
      return;
    }

    // A question of Saarthi's: it stands on Home, in the trip and in the chat, so with the app in front a banner is enough.
    if (type == 'question') unawaited(MeStore.instance.refresh(now: true));

    // "Walk me home": the "Are you safe?" question is drawn with its buttons; Home's card follows the server.
    if (type == 'checkin_due') {
      unawaited(CheckIns.instance.onPush(data));
      return;
    }
    if (type == 'checkin_missed') unawaited(CheckIns.instance.refresh());

    // A long job (reading a trip) finished: no notification when its screen is showing it.
    if (type == 'job_done') {
      final job = data['job'] as String?;
      if (job != null && BackgroundJobs.onScreen.contains(job)) return;
      BackgroundJobs.finished.value = job;
    }

    final route = data['route'] as String?;
    // The morning brief: Home's "Right now" card shows the same items, fresh.
    if (type == 'daily_brief') NowCard.reload.value++;
    if (type == 'group_sos' || type == 'mesh_sos') {
      GroupSosAlerts.instance.show(SosAlert(
        key: tag ?? data['sos_id']?.toString() ?? data['tourist_id']?.toString() ?? message.messageId ?? 'push-sos',
        title: title ?? 'Someone needs help',
        body: body,
        latitude: double.tryParse('${data['latitude'] ?? data['lat'] ?? ''}'),
        longitude: double.tryParse('${data['longitude'] ?? data['lng'] ?? ''}'),
        route: route,
      ));
      return;
    }
    AppEvents.instance.emit(AppEvent(
      id: tag ?? 'push-${message.messageId ?? DateTime.now().microsecondsSinceEpoch}',
      kind: switch (type) {
        'chat' => AppEventKind.chat,
        'geofence_alert' || 'authority_alert' || 'zone_alert' || 'sos_resolved' || 'rendezvous' ||
        'checkin_alert' || 'checkin_missed' || 'checkin_safe' || 'ride_shared' || 'sos_desk' =>
          AppEventKind.safety,
        _ => AppEventKind.system,
      },
      severity: switch (type) {
        // An area alert from the alerts engine: critical when the danger is where the traveller is.
        'zone_alert' => data['critical'] == '1' ? AppEventSeverity.critical : AppEventSeverity.warning,
        // Someone in a group missed their check-in: their location is now on the group map.
        'checkin_alert' => AppEventSeverity.critical,
        // The desk following up the traveller's own SOS ("call 112", "are you safe now?").
        'sos_desk' => AppEventSeverity.critical,
        'geofence_alert' || 'authority_alert' || 'checkin_missed' => AppEventSeverity.warning,
        _ => AppEventSeverity.info,
      },
      title: title ?? 'Saarthi',
      body: body,
      channelId: PushChannels.resolve(androidChannelId: n?.android?.channelId, type: type),
      route: route,
    ));
  }

  /// Opens the screen named by the push's `data.route` (validated against the routes).
  void _open(RemoteMessage message) => appDeepLinks.handlePayload(message.data['route'] as String?);
}

/// Pushes received while the app is in the background or closed. Android shows notification
/// messages itself (on the channel the backend names). Chat pushes are data only: they are drawn here
/// as the app's own chat notification, with Reply (handed to chat when it runs, see ChatPush).
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
  final type = message.data['type'];
  if (type == 'chat' && message.notification == null) {
    await ChatPush.showInBackground(message.data);
  } else if ((type == 'decision' || type == 'decision_done') && message.notification == null) {
    await DecisionNotes.show(message.data);
    Decisions.tellApp(plan: type == 'decision_done');
  } else if (type == 'question' && message.notification == null) {
    await QuestionNotes.show(message.data);
  } else if (type == 'checkin_due' && message.notification == null) {
    await CheckInNotes.showDue(message.data);
  }
}
