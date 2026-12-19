import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Server work that outlives the screen that started it (reading a trip from tickets, for one).
///
/// The screen saves the job when it starts it, so leaving and coming back finds it again at the step
/// it reached; the server sends a notification when it finishes while nobody is looking. The screen
/// marks the job it shows in [onScreen], so a push for that job is not also shown as a notification.
class BackgroundJobs {
  BackgroundJobs._();

  static final instance = BackgroundJobs._();

  /// Jobs a screen is showing right now.
  static final Set<String> onScreen = {};

  /// Bumped when a job finishes while the app is open (a push arrived), so a screen can refresh.
  static final ValueNotifier<String?> finished = ValueNotifier(null);

  static const _prefix = 'bg_job_';
  static const _keep = Duration(hours: 23);

  /// Saves the running job of [kind] with what the screen needs to show it again.
  Future<void> save(String kind, String job, {Map<String, Object?> extra = const {}}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      '$_prefix$kind',
      jsonEncode({'job': job, 'at': DateTime.now().millisecondsSinceEpoch, ...extra}),
    );
  }

  /// The saved job of [kind], or null (none, or older than a day: the server has let it go).
  Future<SavedJob?> load(String kind) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('$_prefix$kind');
    if (raw == null) return null;
    try {
      final j = (jsonDecode(raw) as Map).cast<String, Object?>();
      final at = DateTime.fromMillisecondsSinceEpoch((j['at'] as num?)?.toInt() ?? 0);
      if (DateTime.now().difference(at) > _keep || j['job'] is! String) {
        await clear(kind);
        return null;
      }
      return SavedJob(job: j['job']! as String, at: at, extra: j);
    } catch (_) {
      await clear(kind);
      return null;
    }
  }

  Future<void> clear(String kind) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('$_prefix$kind');
  }
}

class SavedJob {
  const SavedJob({required this.job, required this.at, required this.extra});

  final String job;
  final DateTime at;
  final Map<String, Object?> extra;
}
