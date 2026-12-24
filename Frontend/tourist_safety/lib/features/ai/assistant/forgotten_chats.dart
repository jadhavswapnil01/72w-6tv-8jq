// lib/features/ai/assistant/forgotten_chats.dart
//
// A chat deleted on the phone goes on the server too, so that Saarthi does not come back to it in the next one. Without internet it waits here.
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/net/connectivity_service.dart';
import 'chat_v2_api.dart';

abstract final class ForgottenChats {
  static const key = 'ai_chats_to_forget';

  static Future<void> add(String conversationId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(key, [...?prefs.getStringList(key), conversationId]);
    await send();
  }

  /// Tells the server about those it does not know of yet.
  static Future<void> send() async {
    final prefs = await SharedPreferences.getInstance();
    for (final id in [...?prefs.getStringList(key)]) {
      if (!ConnectivityService.instance.current.serverUsable) return;
      try {
        await ChatV2Api.instance.send('DELETE', '/v2/chat/${Uri.encodeComponent(id)}');
      } catch (e) {
        debugPrint('[assistant] a deleted chat waits for the server: $e');
        return;
      }
      await prefs.setStringList(key, [...?prefs.getStringList(key)]..remove(id));
    }
  }
}
