import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'assistant_store.dart';

/// Preference keys that describe where the traveller has been or what the assistant knows of them.
const _personalKeys = ['ai_last_city', 'ai_last_city_cell', 'ai_guide_sync_at'];

/// Removes what the assistant keeps about the signed-in traveller: saved conversations and the
/// remembered city. Called from `DatabaseService.clearAllData`, i.e. at every sign-out. Their
/// sharing choices (AssistantPrivacy) stay; they describe the phone's settings, not the person.
Future<void> wipeAssistantData() async {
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
}
