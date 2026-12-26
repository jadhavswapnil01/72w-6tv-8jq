// lib/core/session/session_cleanup.dart
//
// NEW FILE (S2). Everything that must go when a user signs out or a different user signs in.
//
// Order matters: live things are stopped BEFORE the database is wiped, so nothing keeps reading
// a wiped DB or a dead token.

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../app/shell/shell_tabs.dart';
import '../../features/ai/assistant/city_context.dart';
import '../../features/chat/chat_service.dart';
import '../../features/chat/ui/chat_screen.dart';
import '../../features/chat/ui/chat_sections.dart';
import '../../features/dev/dev_access.dart';
import '../../features/feedback/thumbs.dart';
import '../../features/groups/group_repository.dart';
import '../../features/me/me_store.dart';
import '../../features/mesh/mesh_keys_sync.dart';
import '../../features/people/group_photos.dart';
import '../../features/people/person_photos.dart';
import '../../features/trips/trip_import_screen.dart';
import '../../main_screen.dart';
import '../../services/database_service.dart';
import '../../services/pending_ops_service.dart';
import '../../services/profile_photo_service.dart';
import '../../services/sse_manager.dart';
import '../push/push_address.dart';

abstract final class SessionCleanup {
  /// Sign-out. Idempotent: AuthState may stop some of these too.
  static Future<void> run() async {
    // 1. Stop what talks to the server and the database.
    await _step('live updates', () => SSEManager().disconnect());
    await _step('chat', ChatService.instance.stop); // closes the session, wipes chat db/keys/voice notes
    await _step('mesh keys', MeshKeysSync.instance.clear);
    await _step('pending operations', PendingOps.instance.clear);
    await _step('group repository', GroupRepository.instance.reset);
    await _step('thumbs', Thumbs.instance.clear);
    await _step('developer section', DevAccess.instance.clear);
    await _step('understanding', MeStore.instance.clear); // after its switch went off: an answer on its way is then dropped

    // 2. Caches on disk and in memory.
    await _step('photo caches', _clearPhotoCaches);
    await _step('city context', CityContext.instance.clear);
    await _step('database', DatabaseService().clearAllData);
    _resetUi();

    // 3. This device must stop receiving the previous user's pushes.
    //    (Also make the backend's /auth/logout clear the stored fcm_token.)
    await _step('push address', PushAddress.instance.revoke);
  }

  /// Sign-in / registration, BEFORE the new token is saved: if the data on the phone belongs to
  /// someone else (the sign-out wipe was skipped, the app was killed, the session expired and a
  /// different person signed in), it is wiped now.
  static Future<void> bindUser(String userId) async {
    final wiped = await DatabaseService().bindCacheOwner(userId);
    if (!wiped) return;
    await _step('photo caches', _clearPhotoCaches);
    await _step('thumbs', Thumbs.instance.clear);
    await _step('developer section', DevAccess.instance.clear);
    await _step('understanding', MeStore.instance.clear); // after its switch went off: an answer on its way is then dropped
    await _step('city context', CityContext.instance.clear);
    _resetUi();
  }

  static Future<void> _clearPhotoCaches() async {
    await GroupPhotos.instance.clear();
    await PersonPhotos.instance.clear();
    await ProfilePhotoService().clearCache();
  }

  static void _resetUi() {
    ChatSections.unread.value = 0;
    ChatSections.current.value = ChatSection.messages;
    ChatScreen.forgetDrafts();
    TripImportScreen.forget();
    MainShell.currentTab.value = ShellTabs.home;
    MainShell.isNavBarVisible.value = true;
  }

  static Future<void> _step(String what, Future<void> Function() job) async {
    try {
      await job();
    } catch (e) {
      debugPrint('[session] cleanup ($what): $e');
    }
  }
}