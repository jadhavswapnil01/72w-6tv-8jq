import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Frees the model's memory when it is not needed, so a 1-2 GB model does not sit in the same
/// process as the guardian and the SOS mesh (which Android may kill under memory pressure).
///
/// * unloads after [idleAfter] with no question running;
/// * unloads sooner ([backgroundAfter]) once the app is in the background;
/// * unloads at once on a memory-pressure warning, or right after the running answer when one is
///   being written.
///
/// It loads again on the next question (a few seconds). Attach once from [ActiveModel].
class ModelLifecycle with WidgetsBindingObserver {
  ModelLifecycle._();

  static final instance = ModelLifecycle._();

  Duration idleAfter = const Duration(minutes: 4);
  Duration backgroundAfter = const Duration(seconds: 60);

  Future<void> Function()? _unload;
  var _attached = false;
  var _busy = 0;
  var _unloadWhenDone = false;
  Timer? _timer;

  /// Registers [unload] and starts watching the app. Safe to call again.
  void attach(Future<void> Function() unload) {
    _unload = unload;
    if (!_attached) {
      WidgetsBinding.instance.addObserver(this);
      _attached = true;
    }
    _arm(idleAfter);
  }

  /// An answer starts.
  void begin() {
    _busy++;
    _timer?.cancel();
  }

  /// An answer ended (finished, stopped or failed).
  void end() {
    if (_busy > 0) _busy--;
    if (_busy > 0) return;
    if (_unloadWhenDone) {
      _unloadWhenDone = false;
      unawaited(_fire());
    } else {
      _arm(_inBackground ? backgroundAfter : idleAfter);
    }
  }

  var _inBackground = false;

  void _arm(Duration after) {
    _timer?.cancel();
    if (_unload == null) return;
    _timer = Timer(after, () => unawaited(_fire()));
  }

  Future<void> _fire() async {
    if (_busy > 0) {
      _unloadWhenDone = true;
      return;
    }
    final unload = _unload;
    if (unload == null) return;
    debugPrint('[ai] unloading the model (idle or memory pressure)');
    try {
      await unload();
    } catch (e) {
      debugPrint('[ai] unload failed: $e');
    }
  }

  @override
  void didHaveMemoryPressure() => unawaited(_fire());

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        _inBackground = true;
        if (_busy == 0) _arm(backgroundAfter);
      case AppLifecycleState.resumed:
        _inBackground = false;
        if (_busy == 0) _arm(idleAfter);
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }
}
