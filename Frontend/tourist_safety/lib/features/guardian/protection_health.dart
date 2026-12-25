import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/prompt_coordinator.dart';
import '../../app/routes.dart';
import '../onboarding/protection_setup_screen.dart';
import '../../core/permissions/permission_orchestrator.dart';
import '../../core/permissions/system_permissions.dart';

abstract final class ProtectionHealth {
  static const _key = 'protection_health_nudged_at';
  static const _every = Duration(days: 3);
  static const _watched = {Need.location, Need.locationServices, Need.backgroundLocation, Need.batteryOptimization};

  /// What would stop protection in the background, only while the user wants it on.
  static Future<List<Need>> problems() async {
    final status = await SaarthiCore.getStatus();
    if (!status.enabled) return const [];
    final report = await permissions.report(Feature.guardian);
    return [
      for (final e in report.states.entries)
        if (_watched.contains(e.key) && e.value != NeedState.granted) e.key,
    ];
  }

  static String messageFor(Need need) => switch (need) {
        Need.batteryOptimization => 'Battery saving may stop Saarthi protection in the background. Allow unrestricted battery use.',
        Need.backgroundLocation => 'Allow location "all the time" so protection keeps working with the screen off.',
        Need.locationServices => 'Location is off. Turn it on for live safety scores.',
        _ => 'Saarthi needs location access to protect you.',
      };

  /// The permissions page is on screen (first-run setup or Settings): a snackbar sending the user to it
  /// would open it a second time.
  static bool pageOpen = false;

  static Future<void> nudge(BuildContext context) async {
    try {
      // The first-run setup asks for all of this itself: never race it with a snackbar. Nor talk over
      // another prompt (a tour, the setup page queued or showing).
      if (pageOpen || !await protectionSetupOffered() || PromptCoordinator.instance.isBusy) return;
      final prefs = await SharedPreferences.getInstance();
      final last = prefs.getInt(_key);
      final now = DateTime.now().millisecondsSinceEpoch;
      if (last != null && now - last < _every.inMilliseconds) return;
      final found = await problems();
      if (found.isEmpty || !context.mounted || pageOpen || PromptCoordinator.instance.isBusy) return;
      await prefs.setInt(_key, now);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(messageFor(found.first)),
          persist: MediaQuery.accessibleNavigationOf(context),
          duration: const Duration(seconds: 10),
          action: SnackBarAction(
            label: 'Fix',
            onPressed: () {
              if (!pageOpen) context.push(Routes.settingsPermissions);
            },
          ),
        ),
      );
    } catch (e) {
      debugPrint('[protection] health check failed: $e');
    }
  }
}
