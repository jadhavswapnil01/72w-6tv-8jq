import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../reminders/did_reminders.dart';
import 'assistant_store.dart';
import 'chat_memory.dart';
import 'forgotten_chats.dart';

/// Preference keys that describe where the traveller has been or what the assistant knows of them.
const _personalKeys = [
  'ai_last_city', 'ai_last_city_cell', 'ai_last_city_names', 'ai_last_city_seen', 'ai_guide_sync_at', 'ai_answer_length', //
  ForgottenChats.key,
];

/// Removes what the assistant keeps about the signed-in traveller: saved conversations, reminders at a time and
/// the remembered city (reminders at a place are the native core's, which clears them itself). Called from `DatabaseService.clearAllData`, i.e. at every sign-out. Their
/// sharing choices (AssistantPrivacy) stay; they describe the phone's settings, not the person.
Future<void> wipeAssistantData() async {
  ChatMemory.instance.forget();
  try {
    await AssistantStore.instance.clearAll();
  } catch (e) {
    debugPrint('[assistant] could not clear chats: $e');
  }
  try {
    final prefs = await SharedPreferences.getInstance();
    for (final k in _personalKeys) {
      await prefs.remove(k);
    }
  } catch (e) {
    debugPrint('[assistant] could not clear remembered city: $e');
  }
  try {
    await DidReminders.instance.clear();
  } catch (e) {
    debugPrint('[assistant] could not clear reminders: $e');
  }
}
