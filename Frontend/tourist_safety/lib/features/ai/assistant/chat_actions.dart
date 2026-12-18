import 'dart:async';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:url_launcher/url_launcher.dart';

import '../../../app/routes.dart';
import '../../../app/theme/tokens.dart';
import '../../../core/notifications/app_notifications.dart';
import '../../../core/push/push_channels.dart';
import '../../../utils/app_colors.dart';
import '../../guide/city_pack.dart';
import '../../reminders/place_reminders.dart';
import '../../reminders/reminders_screen.dart';
import 'chat_v2.dart';
import 'chat_v2_api.dart';

/// The icon of a button kind.
IconData chatActionIcon(String kind) => switch (kind) {
  'call' => Iconsax.call,
  'open_map' => Iconsax.routing_2,
  'add_to_trip' => Iconsax.add_square,
  'reminder' => Iconsax.clock,
  'place_reminder' => Iconsax.location_tick,
  'share_location' => Iconsax.location_tick,
  'show_sos' => Iconsax.danger,
  'open_screen' => Iconsax.export_3,
  _ => Iconsax.arrow_right_3,
};

/// The route of a screen Saarthi can open (the server's `SCREENS`); a city guide or arrival brief
/// for [city] when it is on the phone, else the list of guides.
Future<String?> screenRoute(String? screen, {String? city}) async {
  switch (screen) {
    case 'guide' || 'arrival':
      final packs = await CityPacks.instance.onPhone();
      final want = (city ?? '').toLowerCase().trim();
      final p = packs.where((p) => p.name.toLowerCase() == want).firstOrNull ??
          (want.length >= 3 ? packs.where((p) => p.name.toLowerCase().contains(want)).firstOrNull : null);
      if (p == null) return Routes.cityGuides;
      return screen == 'guide' ? Routes.cityGuide(p.id) : Routes.arrival(p.id);
  }
  return switch (screen) {
    'home' => Routes.home,
    'trip' => Routes.trip,
    'trip_import' => Routes.tripImport,
    'guides' => Routes.cityGuides,
    'map' => Routes.map,
    'groups' => Routes.groups,
    'chats' => Routes.chat,
    'sos' => Routes.sos,
    'share_location' => Routes.shareLocation,
    'mesh' => Routes.mesh,
    'medical' => Routes.medical,
    'emergency_profile' => Routes.settingsEmergencyProfile,
    'safety_settings' => Routes.settingsSafety,
    'permissions' => Routes.settingsPermissions,
    'privacy' => Routes.settingsPrivacy,
    'saarthi_settings' => Routes.saarthiSettings,
    'offline_models' => Routes.models,
    'storage' => Routes.settingsStorage,
    'profile' => Routes.profile,
    'settings' => Routes.settings,
    'update' => Routes.update,
    'walk_me_home' => Routes.checkIn,
    'ride_check' => Routes.ride,
    'help' => Routes.help,
    _ => null,
  };
}

/// A place named on the answer's cards, with where it is.
typedef CardPlace = ({String name, double lat, double lng, String? city});

/// Finds [name] among the places on [cards] (place card, list, day plan, map pins).
CardPlace? placeOnCards(List<Map<String, Object?>> cards, String? name) {
  final all = <CardPlace>[];
  void add(Object? n, Object? lat, Object? lng, [Object? city]) {
    if (n is String && lat is num && lng is num) {
      all.add((
        name: n,
        lat: lat.toDouble(),
        lng: lng.toDouble(),
        city: city is String ? city : null,
      ));
    }
  }

  for (final c in cards) {
    switch (c['type']) {
      case 'place_card':
        add(c['name'], c['lat'], c['lng']);
      case 'place_list':
        for (final i in (c['items'] as List? ?? const []).whereType<Map>()) {
          add(i['name'], i['lat'], i['lng']);
        }
      case 'day_timeline':
        for (final s in (c['stops'] as List? ?? const []).whereType<Map>()) {
          add(s['name'], s['lat'], s['lng']);
        }
      case 'map_preview':
        for (final p in (c['pins'] as List? ?? const []).whereType<Map>()) {
          final label = '${p['label'] ?? ''}'.replaceFirst(
            RegExp(r'^\d+\.\s*'),
            '',
          );
          add(label, p['lat'], p['lng']);
        }
    }
  }
  if (all.isEmpty) return null;
  if (name == null || name.trim().isEmpty)
    return all.length == 1 ? all.first : null;
  final want = name.toLowerCase().trim();
  return all.where((p) => p.name.toLowerCase() == want).firstOrNull ??
      all
          .where(
            (p) =>
                p.name.toLowerCase().contains(want) ||
                want.contains(p.name.toLowerCase()),
          )
          .firstOrNull;
}

/// Runs a button Saarthi offered. Opening a map or the SOS screen happens at once; calling,
/// adding to the trip, reminders and sharing location ask first.
Future<void> runChatAction(
  BuildContext context,
  ChatAction a, {
  List<Map<String, Object?>> cards = const [],
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  void tell(String text) => messenger?.showSnackBar(
    SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
  );

  try {
    switch (a.kind) {
      case 'show_sos':
        await context.push(Routes.sos);
      case 'share_location':
        await context.push(Routes.shareLocation);
      case 'open_screen':
        final route = await screenRoute(a.param('screen'), city: a.param('city'));
        if (!context.mounted) return;
        if (route == null) {
          tell('This version of the app does not have that screen.');
        } else if (Routes.tabs.contains(route)) {
          context.go(route); // a tab: switch to it rather than stacking a second copy
        } else {
          await context.push(route);
        }
      case 'open_map':
        final place = a.param('place');
        final at = placeOnCards(cards, place);
        final ok = at != null
            ? await launchUrl(
                Uri.https('www.google.com', '/maps/dir/', {
                  'api': '1',
                  'destination': '${at.lat},${at.lng}',
                }),
                mode: LaunchMode.externalApplication,
              )
            : place != null &&
                  await launchUrl(
                    Uri.https('www.google.com', '/maps/search/', {
                      'api': '1',
                      'query': place,
                    }),
                    mode: LaunchMode.externalApplication,
                  );
        if (!ok) tell('Could not open the map.');
      case 'call':
        final number = a.param('number');
        if (number == null) return;
        final yes = await _confirm(
          context,
          icon: Iconsax.call,
          title: 'Call $number?',
          body: 'Your phone opens the dialer with this number.',
          action: 'Call',
        );
        if (yes) await launchUrl(Uri(scheme: 'tel', path: number));
      case 'add_to_trip':
        final at = placeOnCards(cards, a.param('place'));
        if (at == null) {
          tell('Saarthi could not tell where that place is. Ask about it first.');
          return;
        }
        final date = a.param('date');
        if (!context.mounted) return;
        final yes = await _confirm(
          context,
          icon: Iconsax.add_square,
          title: 'Add ${at.name} to your trip?',
          body: date == null
              ? 'It is added to your itinerary, and its city guide is kept on this phone.'
              : 'It is added to your itinerary for $date, and its city guide is kept on this phone.',
          action: 'Add',
        );
        if (!yes) return;
        final added = await ChatV2Api.instance.addTripStop(
          name: at.name,
          lat: at.lat,
          lng: at.lng,
          city: at.city,
          date: date,
        );
        tell(
          added
              ? '${at.name} is in your trip.'
              : '${at.name} was already in your trip.',
        );
      case 'reminder':
        if (!context.mounted) return;
        await _reminder(context, a, tell);
      case 'place_reminder':
        // The sheet, filled in, is the confirmation: they see the note, the place and how close, and tap Set.
        final lat = double.tryParse(a.param('lat') ?? '');
        final lng = double.tryParse(a.param('lng') ?? '');
        final name = a.param('place') ?? a.param('city') ?? '';
        final reach = a.param('reach');
        final saved = await showReminderSheet(
          context,
          note: a.param('note') ?? a.label,
          place: lat != null && lng != null ? ReminderPlace(name, lat, lng, city: reach == 'city') : null,
          search: lat == null || lng == null ? name : null,
          reach: switch (reach) {
            'city' => ReminderReach.city,
            'area' => ReminderReach.area,
            'place' => ReminderReach.place,
            _ => null,
          },
          alarm: a.param('alarm') == 'true',
        );
        if (saved) tell(name.isEmpty ? 'Reminder set.' : 'Reminder set for $name.');
    }
  } on ChatV2Exception catch (e) {
    tell(e.message);
  } catch (e) {
    debugPrint('[assistant] action ${a.kind} failed: $e');
    tell('That did not work. Try again.');
  }
}

Future<void> _reminder(
  BuildContext context,
  ChatAction a,
  void Function(String) tell,
) async {
  final now = DateTime.now();
  final note = a.param('note') ?? a.label;
  DateTime? when;
  final minutes = num.tryParse(a.param('minutes') ?? '');
  if (minutes != null && minutes > 0) {
    when = now.add(Duration(minutes: minutes.round()));
  } else {
    final day = DateTime.tryParse(a.param('date') ?? '') ?? now;
    final hm = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch(a.param('time') ?? '');
    if (hm != null) {
      when = DateTime(
        day.year,
        day.month,
        day.day,
        int.parse(hm[1]!),
        int.parse(hm[2]!),
      );
    }
  }
  if (when == null || when.isBefore(now)) {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(now.add(const Duration(hours: 1))),
      helpText: 'Remind me at',
    );
    if (picked == null) return;
    when = DateTime(now.year, now.month, now.day, picked.hour, picked.minute);
    if (when.isBefore(now)) when = when.add(const Duration(days: 1));
  }
  if (!context.mounted) return;
  final at = MaterialLocalizations.of(
    context,
  ).formatTimeOfDay(TimeOfDay.fromDateTime(when));
  final sameDay =
      when.year == now.year && when.month == now.month && when.day == now.day;
  final yes = await _confirm(
    context,
    icon: Iconsax.clock,
    title: 'Remind you at $at${sameDay ? '' : ' on ${when.day}/${when.month}'}?',
    body: note,
    action: 'Set reminder',
  );
  if (!yes) return;
  await scheduleReminder(when, note);
  tell('Reminder set for $at.');
}

/// A local notification at [when] that reads [note]. Works without the network.
Future<void> scheduleReminder(DateTime when, String note) async {
  await AppNotifications.instance.ensureInitialized();
  final channel = PushChannels.all.firstWhere(
    (c) => c.id == PushChannels.general,
    orElse: () => PushChannels.all.last,
  );
  await AppNotifications.instance.plugin.zonedSchedule(
    id: when.millisecondsSinceEpoch ~/ 1000 & 0x7fffffff,
    title: 'Saarthi reminder',
    body: note,
    // The same instant in UTC: no time zone database needed.
    scheduledDate: tz.TZDateTime.from(when, tz.UTC),
    notificationDetails: NotificationDetails(
      android: AndroidNotificationDetails(
        channel.id,
        channel.name,
        channelDescription: channel.description,
        importance: Importance.high,
        priority: Priority.high,
        styleInformation: BigTextStyleInformation(note),
      ),
    ),
    // Inexact needs no special permission; Android may deliver it a few minutes late.
    androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
  );
}

Future<bool> _confirm(
  BuildContext context, {
  required IconData icon,
  required String title,
  required String body,
  required String action,
}) async {
  final yes = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          0,
          AppSpacing.lg,
          AppSpacing.lg,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.12),
                    borderRadius: AppRadii.mdAll,
                  ),
                  child: Icon(icon, size: 20, color: AppColors.primary),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              body,
              style: TextStyle(
                fontSize: 14,
                height: 1.4,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('Not now'),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: Text(action),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
  return yes ?? false;
}
