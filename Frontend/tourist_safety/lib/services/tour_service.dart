// lib/services/tour_service.dart
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app/prompt_coordinator.dart';

class TourService {
  static final TourService _instance = TourService._internal();
  factory TourService() => _instance;
  TourService._internal();

  static const String homeTour      = 'tour_v1_home';
  static const String mapTour       = 'tour_v1_map';
  static const String groupsTour    = 'tour_v1_groups';
  static const String itineraryTour = 'tour_v1_itinerary';
  static const String chatTour      = 'tour_v2_chat';
  static const String messagesTour  = 'tour_v1_messages';

  /// Set to true ONLY from login/register screen before pushing to dashboard.
  /// Auto-login via saved token must NOT set this.
  static bool _freshLogin = false;
  static bool get isFreshLogin => _freshLogin;
  static void markFreshLogin()  => _freshLogin = true;
  static void clearFreshLogin() => _freshLogin = false;

  /// Returns true only when the user just logged in/registered AND
  /// this specific tour has never been completed.
  Future<bool> shouldShow(String tourKey) async {
    if (!_freshLogin) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      return !(prefs.getBool(tourKey) ?? false);
    } catch (_) {
      return false;
    }
  }

  Future<void> markSeen(String tourKey) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(tourKey, true);
    } catch (_) {}
  }

  /// Bumped by [replay]: Home, Chat, Map and Groups listen and show their tours again.
  static final ValueNotifier<int> replays = ValueNotifier(0);

  /// Settings > "Replay the tour": every screen's tour shows once more, starting now.
  Future<void> replay() async {
    await resetAll();
    markFreshLogin();
    // The prompt queue remembers what it showed this session and would drop the tours silently.
    PromptCoordinator.instance.forget((id) => id.startsWith('tour:'));
    replays.value++;
  }

  Future<void> resetAll() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final k in [homeTour, mapTour, groupsTour, itineraryTour, chatTour, messagesTour]) {
        await prefs.remove(k);
      }
    } catch (_) {}
  }
}