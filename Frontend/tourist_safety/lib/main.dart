import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import 'app/app.dart';
import 'app/auth_state.dart';
import 'app/theme/app_theme.dart';
import 'features/chat/chat_headless.dart';
import 'features/chat/chat_push.dart';
import 'features/chat/chat_reply.dart';
import 'features/chat/chat_service.dart';
import 'features/dev/dev_flags.dart';
import 'core/logging/diag_log.dart';
import 'core/logging/release_logging.dart';
import 'core/net/connectivity_service.dart';
import 'core/net/restore_hub.dart';
import 'core/net/resync_bus.dart';
import 'core/net/saarthi_http_client.dart';
import 'services/firebase_service.dart';
import 'utils/theme_manager.dart';

/// The app's one HTTP client: timeouts, pooling, reachability reporting (see saarthi_http_client.dart).
final SaarthiHttpClient appHttpClient = SaarthiHttpClient();

/// `runWithClient` wraps the WHOLE app (it must run before the bindings are created): every
/// `http.get/post/...` and `http.Client()` below this point uses [appHttpClient].
Future<void> main() => http.runWithClient(_main, () => appHttpClient);

/// Chat with the app's screen closed: the native ChatHeadless runs this in an engine with no UI.
@pragma('vm:entry-point')
Future<void> chatHeadlessMain() => http.runWithClient(() async {
  installReleaseLogging();
  await runChatHeadless();
}, () => appHttpClient);

/// Only what the first frame needs is awaited here (in parallel, a few ms each); everything
/// else starts after the first frame (see app/bootstrap.dart).
Future<void> _main() async {
  installReleaseLogging();
  DiagLog.instance.install();
  WidgetsFlutterBinding.ensureInitialized();
  // Phones are portrait-only (the floating bars are designed for it). On tablets/foldables Android 16
  // overrides this; appChrome's 640 dp column and scrollable screens keep that case usable.
  await SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp, DeviceOrientation.portraitDown]);
  debugPrint('[startup] main start ${DateTime.now().toIso8601String()}');
  await Future.wait<void>([
    _guard('firebase', () => Firebase.initializeApp()),
    _guard('theme', () => ThemeManager().initialize()),
    // Developer switches (Act offline) apply before anything talks to the server or starts chat.
    _guard('dev flags', () => DevFlagsService.instance.load()),
    _guard('diag log', () => DiagLog.instance.load()),
  ]);
  FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
  registerFontLicenses();

  // Network truth starts with the app (not after sign-in): the welcome and login screens need it
  // too. Cheap: a link listener, then one probe. Not awaited, the first frame never waits for it.
  unawaited(ConnectivityService.instance.start());
  ResyncBus.instance.start();
  RestoreHub.instance.start();
  ChatReply.listen(); // replies typed into chat notifications while the app runs
  ChatPush.listen(ChatService.instance.notifyPush); // chat pushes received in the background

  debugPrint('[startup] runApp ${DateTime.now().toIso8601String()}');
  runApp(
    ListenableBuilder(
      listenable: AuthState.instance,
      builder: (context, _) => ProviderScope(
        key: ValueKey(AuthState.instance.epoch),
        child: const SaarthiApp(),
      ),
    ),
  );
  WidgetsBinding.instance.addPostFrameCallback(
    (_) => debugPrint('[startup] first frame ${DateTime.now().toIso8601String()}'),
  );
}

Future<void> _guard(String name, Future<Object?> Function() init) async {
  try {
    await init();
  } catch (e) {
    debugPrint('[startup] $name failed: $e');
  }
}
