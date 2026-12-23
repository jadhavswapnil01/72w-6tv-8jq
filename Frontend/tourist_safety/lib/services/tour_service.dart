import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app/prompt_coordinator.dart';
import '../app/tour/tour_later.dart';

/// Whether the guided tour is due: once, after signing up or in, and again when asked for in Settings.
class TourService {
  static final TourService _instance = TourService._();
  factory TourService() => _instance;
  TourService._();

  static const _seen = 'tour_v3_app';

  /// Set by the sign-in and sign-up screens only; opening the app with a saved session does not start a tour.
  static bool _freshLogin = false;
  static void markFreshLogin() => _freshLogin = true;

  /// Bumped by [replay]: the app offers its tour again.
  static final ValueNotifier<int> replays = ValueNotifier(0);

  Future<bool> shouldShow() async {
    if (!_freshLogin) return false;
    try {
      return !((await SharedPreferences.getInstance()).getBool(_seen) ?? false);
    } catch (_) {
      return false;
    }
  }

  Future<bool> wasSeen() async {
    try {
      return (await SharedPreferences.getInstance()).getBool(_seen) ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> markSeen() async {
    try {
      await (await SharedPreferences.getInstance()).setBool(_seen, true);
    } catch (_) {}
  }

  /// Settings > "Replay the tour": the small tips come again too.
  Future<void> replay() async {
    TourLater.instance.stop();
    await TourLater.instance.again();
    try {
      await (await SharedPreferences.getInstance()).remove(_seen);
    } catch (_) {}
    markFreshLogin();
    // The prompt queue remembers what it showed this session and would drop the tour silently.
    PromptCoordinator.instance.forget((id) => id.startsWith('tour:'));
    replays.value++;
  }
}
