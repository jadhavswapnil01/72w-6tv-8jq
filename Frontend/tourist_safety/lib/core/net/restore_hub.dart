import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'connectivity_service.dart';

/// Runs every registered sync job when the network is restored (the server confirmed reachable again),
/// once, a moment after the event, all jobs in parallel, each failure contained.
///
///   RestoreHub.instance.start();                                   // once, at app start
///   RestoreHub.instance.register('groups', () => refreshGroups()); // anywhere
class RestoreHub {
  RestoreHub._();

  static final instance = RestoreHub._();

  final _jobs = <String, Future<void> Function()>{};
  StreamSubscription<void>? _sub;
  Timer? _debounce;

  void start([ConnectivityService? connectivity]) {
    _sub ??= (connectivity ?? ConnectivityService.instance).restored.listen((_) {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 400), () => unawaited(runNow()));
    });
  }

  /// Registers (or replaces) the job named [key].
  void register(String key, Future<void> Function() job) => _jobs[key] = job;

  void unregister(String key) => _jobs.remove(key);

  Future<void> runNow() => Future.wait([
        for (final e in _jobs.entries.toList())
          () async {
            try {
              await e.value();
            } catch (err) {
              debugPrint('[restore] ${e.key} failed: $err');
            }
          }(),
      ]);
}

/// For a screen's State: [onNetworkRestored] is called every time the network is restored while the screen
/// is alive (reload your data there).
mixin OnNetworkRestored<T extends StatefulWidget> on State<T> {
  StreamSubscription<void>? _restoredSub;

  void onNetworkRestored();

  @override
  void initState() {
    super.initState();
    _restoredSub = ConnectivityService.instance.restored.listen((_) {
      if (mounted) onNetworkRestored();
    });
  }

  @override
  void dispose() {
    unawaited(_restoredSub?.cancel());
    super.dispose();
  }
}
