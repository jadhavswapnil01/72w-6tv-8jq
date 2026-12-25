// lib/core/session/session_manager.dart
//
// ONE place that ends a session, whatever caused it (Log out button, HTTP 401, account
// deletion, an interrupted earlier sign-out). Order matters:
//   1. stop everything that writes (guardian, chat, SSE, push) so nothing runs against
//      a wiped database or a dead token
//   2. wipe native state (token, mesh keys, learned cell map, mesh files)
//   3. wipe Dart state (photos, chat files, database, prefs, secure storage, image cache)
// A "wipe pending" flag survives a process kill so the next start finishes the job.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart' show getDatabasesPath;

import '../../app/auth_state.dart';
import '../../app/bootstrap.dart' show resetBootstrap;
import '../../app/shell/shell_tabs.dart';
import '../../features/ai/assistant/city_context.dart';
import '../../features/chat/ui/chat_screen.dart';
import '../../features/chat/ui/chat_sections.dart';
import '../../features/groups/group_repository.dart';
import '../../features/mesh/mesh_keys_sync.dart';
import '../../features/onboarding/travel_style.dart';
import '../../features/people/group_photos.dart';
import '../../features/people/person_photos.dart';
import '../../main_screen.dart';
import '../../services/api_service.dart';
import '../../services/database_service.dart';
import '../../services/draft_file_store.dart';
import '../../services/firebase_service.dart';
import '../../services/pending_ops_service.dart';
import '../../services/profile_photo_service.dart';

class SessionManager {
  SessionManager._();
  static final SessionManager instance = SessionManager._();

  static const _pendingKey = 'session.wipe_pending';

  Future<void>? _running;
  final Map<String, FutureOr<void> Function()> _hooks = {};

  /// Completes when no sign-out is in progress. login()/register() await this so a quick
  /// sign-in can never be wiped by the previous user's teardown.
  Future<void> get idle => _running ?? Future<void>.value();

  /// Singletons with per-user state register a clear callback here
  /// (PersonPhotos, GroupPhotos, chat drafts, SosController, CityContext ...).
  void onWipe(String name, FutureOr<void> Function() job) => _hooks[name] = job;

  /// User-initiated sign-out (Log out button).
  Future<void> signOut({bool notifyServer = true}) async {
    final running = _running;
    if (running != null) {
      await running;
      return;
    }
    if (notifyServer) {
      // Capture credentials BEFORE anything is wiped; best effort, 6 s at most.
      final token = await DatabaseService().getValidAuthToken();
      final fcm = await FirebaseService().peekToken();
      await ApiService().serverLogout(token: token, fcmToken: fcm);
    }
    AuthState.instance.markSignedOut(); // routes to Welcome; also starts teardown if it was signed in
    await teardown();
  }

  /// Single-flight. Safe to call from several places at once.
  Future<void> teardown() => _running ??= _runTeardown().whenComplete(() => _running = null);

  /// Startup: finish a sign-out that the system killed half way.
  Future<void> recoverIfInterrupted() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_pendingKey) != true) return;
    await teardown().timeout(const Duration(seconds: 20), onTimeout: () {});
  }

  Future<void> _runTeardown() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_pendingKey, true);
    final failed = <String>[];

    Future<void> step(String name, FutureOr<void> Function() run, {bool critical = false}) async {
      try {
        await Future<void>.sync(run).timeout(const Duration(seconds: 10));
      } catch (e) {
        debugPrint('[session] $name failed: $e');
        if (critical) failed.add(name);
      }
    }

    await step('services', resetBootstrap); // guardian, chat, SSE, push (+ FCM token deleted)
    await step('mesh keys', MeshKeysSync.instance.clear);
    await step('pending ops', PendingOps.instance.clear);
    await step('group repo', GroupRepository.instance.reset);
    await step('native', SaarthiCore.wipeUserData, critical: true);
    await step('profile photos', () => ProfilePhotoService().clearCache());
    await step('group photos', GroupPhotos.instance.clear);
    await step('person photos', PersonPhotos.instance.clear);
    await step('city context', CityContext.instance.clear);
    for (final hook in _hooks.entries.toList()) {
      await step(hook.key, hook.value);
    }
    await step('chat files', _deleteChatFiles, critical: true);
    await step('draft files', DraftFileStore.clearAll);
    await step('database', () => DatabaseService().clearAllData(), critical: true);
    await step('preferences', () => _clearPrefs(prefs));
    await step('secure storage', () => const FlutterSecureStorage().deleteAll(), critical: true);
    _resetUiState();

    if (failed.isEmpty) {
      await prefs.remove(_pendingKey);
    } else {
      debugPrint('[session] wipe incomplete ($failed); will retry at next start');
    }
  }

  Future<void> _deleteChatFiles() async {
    final dbDir = Directory(await getDatabasesPath());
    if (await dbDir.exists()) {
      await for (final entity in dbDir.list()) {
        final name = p.basename(entity.path);
        if (entity is File && (name.startsWith('chat_') || name.startsWith('photo_book'))) await entity.delete();
      }
    }
    final support = (await getApplicationSupportDirectory()).path;
    for (final name in const ['chat_voice', 'book_photos']) {
      final dir = Directory(p.join(support, name));
      if (await dir.exists()) await dir.delete(recursive: true);
    }
  }

  /// Per-user keys only. Device-level settings (theme, protection-setup flag, model downloads)
  /// stay. In debug the keys left behind are printed so new per-user keys get classified.
  Future<void> _clearPrefs(SharedPreferences prefs) async {
    const exact = {
      'fcm.uploaded',
      'guardian_auto_started_for',
      'time_reminders',
      'did_cards',
      'ai_answer_length',
      'trip_view_v2', // the kept trip, with its bookings
      'trip_cleared_v1',
      'trip_marks_v1',
      'trip_roads_v1',
      'trip_roads_v2',
      'trip_money_v1',
      'saved_places_v1',
      'map_show_v1',
      'now_card_v1',
      'photo_ideas_v1',
      'flex.seen',
      'flex.books',
      'flex.taste',
      'profile_cache_v1',
      'ride.live',
      'travel_style.picks',
      'travel_style.synced',
    };
    const prefixes = ['ai_last_city', 'assistant.', 'chat', 'sos', 'mesh', 'groups', 'people', 'person_photos', 'group_photos', 'tour_seen_', 'user.', 'profile.'];
    for (final key in prefs.getKeys().toList()) {
      if (exact.contains(key) || prefixes.any(key.startsWith)) await prefs.remove(key);
    }
    if (kDebugMode) debugPrint('[session] prefs kept: ${prefs.getKeys().toList()}');
  }

  void _resetUiState() {
    ChatSections.unread.value = 0;
    ChatSections.show(ChatSection.messages);
    ChatScreen.forgetDrafts();
    TravelStyle.picks.value = const {};
    MainShell.currentTab.value = ShellTabs.home;
    MainShell.isNavBarVisible.value = true;
    final cache = PaintingBinding.instance.imageCache;
    cache.clear();
    cache.clearLiveImages();
  }
}
