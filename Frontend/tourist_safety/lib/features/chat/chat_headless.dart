import 'dart:ui';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../core/net/connectivity_service.dart';
import '../../services/database_service.dart';
import '../dev/dev_flags.dart';
import 'chat_push.dart';
import 'chat_reply.dart';
import 'chat_service.dart';

/// Chat with the app's screen closed.
///
/// The native side (ChatHeadless.kt) starts a Flutter engine with no UI when messages from phones nearby
/// arrive and the app's screen is gone (swiped from recents, only the protection service alive). The keys and
/// the database live here in Dart, so only this can open them: the real notification with the sender's name,
/// "delivered" back to the sender, and replies typed into the notification. The engine stops as soon as the
/// app's own screen comes back, and that screen's chat takes over.
Future<void> runChatHeadless() async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  try {
    await Firebase.initializeApp();
  } catch (e) {
    debugPrint('[chat] headless: firebase not ready: $e');
  }
  await DevFlagsService.instance.load(); // "Act offline" holds here too
  await ConnectivityService.instance.start(); // the route (internet or Bluetooth) needs the network truth
  final userId = (await DatabaseService().getUserProfile())?.id;
  if (userId == null) {
    debugPrint('[chat] headless: nobody is signed in');
    return;
  }
  ChatReply.listen(); // notification replies come to this chat while it runs
  ChatPush.listen(ChatService.instance.notifyPush); // and chat pushes, so one notification keeps every line
  await ChatService.instance.start(userId); // drains what arrived, notifies, acknowledges
  debugPrint('[chat] headless: chat running without the app screen');
}
