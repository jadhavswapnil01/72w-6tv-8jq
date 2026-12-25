import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../core/net/saarthi_http_client.dart';
import '../core/notifications/app_notifications.dart';
import '../core/notifications/live_alerts.dart';
import '../core/permissions/system_permissions.dart';
import '../features/ai/assistant/assistant_session.dart';
import '../features/ai/models/download_events.dart';
import '../features/ai/models/model_download_manager.dart';
import '../features/ai/offline_setup.dart';
import '../features/ai/rag/city_guides_service.dart';
import '../features/ai/reader/phone_reader.dart';
import '../features/feedback/thumbs.dart';
import '../features/guardian/guardian_session.dart';
import '../features/map/map_warmup.dart';
import '../features/onboarding/protection_setup_screen.dart';
import '../features/onboarding/travel_style.dart';
import '../features/update/update_download.dart';
import '../services/database_service.dart';
import '../services/firebase_service.dart';
import '../services/pending_ops_service.dart';
import '../services/profile_photo_service.dart';
import '../services/sse_manager.dart';
import 'prompt_coordinator.dart';
import 'router.dart';
import 'routes.dart';
import 'startup_runner.dart';
import '../core/session/session_guard.dart';
import '../features/trips/leave_reminders.dart';

Future<void> _afterContent() => StartupGates.firstContent;

/// Post-first-frame work for a signed-in user, in waves instead of all at once:
///
///  wave 1 (now)            what protection and the session need; local work, nothing asks the user anything
///  wave 2 (content ready)  push token, profile photo, model downloads, city guides: heavy or non-urgent
///  prompts                 never here: they go through [PromptCoordinator], one at a time
///
/// The network monitor is started in main() (it must not wait for sign-in).
final StartupRunner _startup = StartupRunner([
  [
    StartupStep('app version', () async {
      final app = await PackageInfo.fromPlatform();
      SaarthiHttpClient.app = '${app.version}+${app.buildNumber}';
    }),
    StartupStep(
      'notifications',
      () => AppNotifications.instance.ensureInitialized(),
    ),
    StartupStep('travel style', _offerTravelStyle),
    StartupStep(
      'protection setup',
      _offerProtectionSetup,
    ), // only queues the page
    StartupStep('guardian', connectGuardian),
    StartupStep('assistant history', () async {
      AssistantSession.instance.attach();
      final user = await DatabaseService().getUserProfile();
      await AssistantSession.instance.restore(user?.id ?? 'signed-in');
    }),
  ],
  [
    StartupStep('session', () async {
      // Only the server saying "no" (401, or the account is gone) signs out; offline or slow changes nothing.
      SessionGuard.instance.start();
      await SessionGuard.instance.check();
    }),
    StartupStep('push', () async {
      final user = await DatabaseService().getUserProfile();
      await FirebaseService().startMessaging(userId: user?.id ?? 'signed-in');
    }, gate: _afterContent),
  ],
  [
    StartupStep('pending ops', () async {
      Thumbs.register();
      PendingOps.instance.start();
    }),
    StartupStep('live updates', () => SSEManager().start()),
    StartupStep('live alerts', () async => LiveAlerts.instance.start()),
  ],
  [
    StartupStep(
      'profile photo',
      () => ProfilePhotoService().fetchPhotoOnStartup(),
      gate: _afterContent,
    ),
    StartupStep(
      'model downloads',
      () async {
        DownloadEvents.instance
            .start(); // BEFORE initialize(): downloads that finished while closed get announced
        try {
          await ModelDownloadManager.instance.initialize();
        } finally {
          // After the models (they share one downloader): an app update downloading in the background, or one
          // that finished while the app was closed. Its notifications open the update page.
          UpdateDownload.instance.onNotificationTap = () => openLocation(Routes.update);
          await UpdateDownload.instance.initialize();
        }
      },
      gate: _afterContent,
      delay: const Duration(seconds: 1),
    ),
    StartupStep('city guides', () async {
      await CityGuidesService.start();
      await OfflineSetup.instance.resume();
    }),
    StartupStep('offline reader', PhoneReader.instance.maybe, delay: const Duration(seconds: 8)),
    StartupStep('map', () async => unawaited(MapWarmup.whenQuiet()), delay: const Duration(seconds: 3)),
  ],
]);

/// Post-frame initialisation for a signed-in user (runs once per sign-in).
Future<void> postFrameInit(WidgetRef ref) => _startup.runOnce();

/// After sign-out: the next sign-in runs the startup work again for the new user.
Future<void> resetBootstrap() async {
  _startup.reset();
  PromptCoordinator.instance.reset();
  StartupGates.reset();
  await disconnectGuardian();
  await SSEManager().disconnect();
  await FirebaseService().stopMessaging();
  await LiveAlerts.instance.stop();
  await DownloadEvents.instance.stop();
  await AssistantSession.instance.forget();
  await LeaveReminders.instance.stop();
}

/// "Make Saarthi yours" once, first of the first-run pages: a few taps that make ideas and answers
/// fit the traveller. Picks made offline are sent to Saarthi's memory at the next start.
Future<void> _offerTravelStyle() async {
  await TravelStyle.load();
  if (await TravelStyle.offered()) {
    if (TravelStyle.picks.value.isNotEmpty && !(await TravelStyle.synced())) {
      unawaited(TravelStyle.save(TravelStyle.picks.value));
    }
    return;
  }
  PromptCoordinator.instance.enqueue(
    PromptTask(id: 'travel-style', priority: 5, run: () async => appRouter.push<void>(Routes.travelStyle)),
  );
}

/// Nothing is asked at startup. The first time a signed-in user opens the app, the protection
/// setup page is queued: it shows after the first screen has its data, alone (no other dialog
/// or tour at the same time), explains each permission and asks only when the user taps.
/// Later the same page is Settings > Permissions.
Future<void> _offerProtectionSetup() async {
  if (!Platform.isAndroid || await protectionSetupOffered()) return;
  final report = await permissions.reportAll(ProtectionSetupScreen.features);
  if (report.missing.isEmpty) {
    await markProtectionSetupOffered();
    return;
  }
  PromptCoordinator.instance.enqueue(
    PromptTask(
      id: 'protection-setup',
      priority: 10,
      // push() completes when the page is closed, which is when the next prompt may start.
      run: () async => appRouter.push<void>(Routes.protectionSetup),
    ),
  );
}
