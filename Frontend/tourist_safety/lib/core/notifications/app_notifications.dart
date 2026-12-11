import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../../features/chat/chat_reply.dart';
import '../push/push_channels.dart';
import 'notification_dispatcher.dart';

/// The single owner of flutter_local_notifications: initialises it once, creates the
/// Saarthi channels, shows system notifications, and dispatches taps (actions or routes).
/// Other services call [ensureInitialized] instead of initialising the plugin themselves,
/// because the plugin keeps only the tap callback of the last initialiser.
///
/// Most code should not call [showPush] directly: emit an `AppEvent` through `AppEvents`
/// so the app-in-front case gets an in-app banner instead.
class AppNotifications {
  AppNotifications._();
  static final AppNotifications instance = AppNotifications._();

  /// Lets SOS notifications open full screen over the lock screen.
  /// OFF by default. Since Android 14 (and Google Play's policy from January 2025) only apps whose
  /// core function is calling or alarms get USE_FULL_SCREEN_INTENT by default; for others the user
  /// has to grant it, and Play may revoke it. Turn on only after declaring it in Play Console and
  /// adding the permission to the manifest (see patches/AndroidManifest.md).
  static bool sosFullScreenIntent = false;

  final FlutterLocalNotificationsPlugin plugin = FlutterLocalNotificationsPlugin();
  final NotificationDispatcher dispatcher = NotificationDispatcher();
  Future<void>? _ready;

  Future<void> ensureInitialized() => _ready ??= _init().catchError((Object e) {
        _ready = null;
        throw e;
      });

  Future<void> _init() async {
    await plugin.initialize(
      settings: const InitializationSettings(android: AndroidInitializationSettings('@drawable/ic_stat_saarthi')),
      onDidReceiveNotificationResponse: (r) => dispatcher.dispatch(actionId: r.actionId, payload: r.payload),
      // Actions that do not open the app (Reply on a chat notification) run in a background isolate.
      onDidReceiveBackgroundNotificationResponse: notificationActionInBackground,
    );
    final android = plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    if (android != null) await _createChannels(android);
    final launch = await plugin.getNotificationAppLaunchDetails();
    final response = launch?.notificationResponse;
    if (launch?.didNotificationLaunchApp == true && response != null) {
      dispatcher.dispatch(actionId: response.actionId, payload: response.payload);
    }
  }

  Future<void> _createChannels(AndroidFlutterLocalNotificationsPlugin android) async {
    var existing = const <AndroidNotificationChannel>[];
    try {
      existing = await android.getNotificationChannels() ?? const [];
    } catch (e) {
      debugPrint('[notifications] could not list channels: $e');
    }
    final byId = {for (final c in existing) c.id: c};
    for (final channel in PushChannels.all) {
      // The SOS channel is created natively first (SosChannel.kt: it can also ask to bypass
      // Do Not Disturb, which this plugin cannot). Creating it here is only the fallback.
      if (channel.alarm && byId.containsKey(channel.id)) continue;
      await android.createNotificationChannel(_androidChannel(channel));
    }
    final sos = byId[PushChannels.sos];
    if (sos != null && sos.importance.value < Importance.high.value) {
      // Android never raises an existing channel: this device keeps a quiet SOS channel until the
      // app data is cleared / the app reinstalled (or the channel id is versioned, see README).
      debugPrint('[notifications] WARNING saarthi_sos exists with importance ${sos.importance.value}; SOS will not be loud');
    }
  }

  static AndroidNotificationChannel _androidChannel(PushChannel c) => AndroidNotificationChannel(
        c.id,
        c.name,
        description: c.description,
        importance: _importance(c.importance),
        showBadge: c.badge,
        playSound: c.importance.index >= ChannelImportance.normal.index,
        enableVibration: c.importance.index >= ChannelImportance.high.index,
        sound: c.alarm ? const UriAndroidNotificationSound('content://settings/system/alarm_alert') : null,
        audioAttributesUsage: c.alarm ? AudioAttributesUsage.alarm : AudioAttributesUsage.notification,
        vibrationPattern: c.alarm ? Int64List.fromList(const [0, 600, 300, 600, 300, 900]) : null,
      );

  static Importance _importance(ChannelImportance i) => switch (i) {
        ChannelImportance.low => Importance.low,
        ChannelImportance.normal => Importance.defaultImportance,
        ChannelImportance.high => Importance.high,
        ChannelImportance.max => Importance.max,
      };

  static Priority _priority(PushChannel c) {
    if (c.alarm || c.importance == ChannelImportance.max) return Priority.max;
    return switch (c.importance) {
      ChannelImportance.high => Priority.high,
      ChannelImportance.low => Priority.low,
      _ => Priority.defaultPriority,
    };
  }

  /// Shows a system notification on [channelId]. [tag] replaces an earlier notification with
  /// the same tag. With a tag the notification id is 0, exactly what Firebase uses for the
  /// pushes it shows itself, so a local notification and a push with the same tag replace each
  /// other instead of both staying.
  Future<void> showPush({
    required String? title,
    required String? body,
    required String channelId,
    String? tag,
    String? route,
    bool fullScreen = false,
    bool autoCancel = true,
    Duration? timeoutAfter,
    String? groupKey,
  }) async {
    if ((title ?? '').isEmpty && (body ?? '').isEmpty) return;
    await ensureInitialized();
    final channel = PushChannels.all.firstWhere((c) => c.id == channelId, orElse: () => PushChannels.all.last);
    final details = AndroidNotificationDetails(
      channel.id,
      channel.name,
      channelDescription: channel.description,
      importance: _importance(channel.importance),
      priority: _priority(channel),
      tag: tag,
      category: channel.alarm ? AndroidNotificationCategory.alarm : null,
      visibility: channel.alarm ? NotificationVisibility.public : null,
      fullScreenIntent: fullScreen && channel.alarm,
      autoCancel: autoCancel,
      timeoutAfter: timeoutAfter?.inMilliseconds,
      groupKey: groupKey,
      styleInformation: BigTextStyleInformation(body ?? ''),
    );
    try {
      await plugin.show(
        id: tag != null ? 0 : DateTime.now().microsecondsSinceEpoch.hashCode & 0x7fffffff,
        title: title,
        body: body,
        notificationDetails: NotificationDetails(android: details),
        payload: route,
      );
    } catch (e) {
      debugPrint('[notifications] show failed: $e');
    }
  }

  /// Removes the notification shown with [tag] (by [showPush], or a push with that tag).
  Future<void> cancel(String tag) async {
    try {
      await ensureInitialized();
      await plugin.cancel(id: 0, tag: tag);
    } catch (e) {
      debugPrint('[notifications] cancel failed: $e');
    }
  }
}
