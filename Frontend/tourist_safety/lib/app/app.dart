import 'dart:async';

import 'theme/app_chrome.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/net/connectivity_service.dart';
import '../core/notifications/app_notifications.dart';
import '../features/chat/chat_service.dart';
import '../features/map/geofence_repository.dart';
import '../features/mesh/mesh_keys_sync.dart';
import '../features/trips/share_inbox.dart';
import '../features/trips/trip_line.dart';
import '../services/api_service.dart';
import '../services/sse_manager.dart';
import '../utils/theme_manager.dart';
import 'auth_state.dart';
import 'bootstrap.dart';
import 'router.dart';
import 'theme/app_theme.dart';
import 'theme/tokens.dart';
import '../features/safety/checkin.dart';
import '../core/session/session_guard.dart';

class SaarthiApp extends ConsumerStatefulWidget {
  const SaarthiApp({super.key});

  @override
  ConsumerState<SaarthiApp> createState() => _SaarthiAppState();
}

class _SaarthiAppState extends ConsumerState<SaarthiApp> {
  AuthStatus _lastStatus = AuthStatus.unknown;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    ApiService.navigatorKey = rootNavigatorKey;
    appDeepLinks
        .start(); // before auth resolves, so a cold-start link rides the splash redirect
    AppNotifications.instance.dispatcher.setRouteHandler(
      appDeepLinks.handlePayload,
    );
    // "Add to trip" from another app's Share menu: opens the trip import (after sign-in when needed).
    unawaited(ShareInbox.instance.start(openLocation));
    AuthState.instance.addListener(_onAuthChanged);
    _lifecycle = AppLifecycleListener(onStateChange: _onLifecycle);
  }

  /// Background: stop server checks at once, close live updates after a grace period.
  void _onLifecycle(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ConnectivityService.instance.setForeground(true);
      unawaited(GeofenceRepository.instance.syncAround());
      // Chat and SOS keys current before the next offline chat needs them; the radio listens again if the
      // offline-chat notification's "Turn off" paused it.
      if (AuthState.instance.status == AuthStatus.signedIn) {
        unawaited(MeshKeysSync.instance.syncIfStale());
        unawaited(TripLineSync.instance.refresh());
        // A check-in answered or moved on while away: the card, the alarm and the positions follow.
        unawaited(CheckIns.instance.refresh());
        ChatService.instance.current.value?.resumed();
        // The account may have been removed while the app slept; only a real answer from the server signs out.
        SessionGuard.instance.onResume();
      }
    }
    if (state == AppLifecycleState.paused)
      ConnectivityService.instance.setForeground(false);
    SSEManager().onAppLifecycle(state);
  }

  void _onAuthChanged() {
    final status = AuthState.instance.status;
    if (status == _lastStatus) return;
    _lastStatus = status;
    if (status == AuthStatus.signedIn) {
      WidgetsBinding.instance.addPostFrameCallback((_) => postFrameInit(ref));
      TripLineSync.instance.start();
      CheckIns.instance.listen();
      unawaited(CheckIns.instance.refresh());
    }
  }

  @override
  void dispose() {
    AuthState.instance.removeListener(_onAuthChanged);
    _lifecycle.dispose();
    appDeepLinks.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ThemeManager(),
      builder: (context, _) => saarthiMaterialApp(
        routerConfig: appRouter,
        themeMode: ThemeManager().materialThemeMode,
      ),
    );
  }
}

/// The app's Material shell: both themes, the theme-switch motion and [appChrome] around every screen.
///
/// material_ui's MaterialApp, so go_router gives builder-only routes Material page transitions
/// (on the SDK's MaterialApp it falls back to pages without any transition).
Widget saarthiMaterialApp({
  required RouterConfig<Object> routerConfig,
  required ThemeMode themeMode,
}) => MaterialApp.router(
  title: 'Saarthi',
  debugShowCheckedModeBanner: false,
  routerConfig: routerConfig,
  theme: buildTheme(Brightness.light),
  darkTheme: buildTheme(Brightness.dark),
  themeMode: themeMode,
  themeAnimationDuration: AppMotion.long,
  themeAnimationCurve: AppMotion.standard,
  // Clear system bars and loading skeletons, in the app's theme rather than the phone's.
  builder: appChrome,
);
