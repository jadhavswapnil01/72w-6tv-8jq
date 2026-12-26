import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Decides how long the phone's own models stay in memory: the one that writes answers and the one that searches the guides.
///
/// Opening one takes a slow phone five to ten seconds, a new conversation with an open one next to nothing. So it stays while somebody
/// is in the chat and the phone has to answer ([wanted]), and goes soon after that: it takes up to 2 GB in the same process as the
/// guardian and the SOS mesh, which Android must not have a reason to end.
///
/// | Where they are                                 | It goes after            |
/// |------------------------------------------------|--------------------------|
/// | In the chat, without internet                  | [rest] without a question |
/// | On another page, or the internet is back       | [away]                   |
/// | In another app, or the screen is off           | [gone]                   |
///
/// An answer that is being written is always finished first. Android's notes that memory is getting low count only outside the chat:
/// opening the model causes them itself, so it would be opened again for every question. (Android calls them ineffective and has not sent
/// them since version 14. With a foreground service running it does not tell either that the app left the screen: hence the clocks.)
class ModelLifecycle with WidgetsBindingObserver {
  ModelLifecycle._();

  static final instance = ModelLifecycle._();

  static const rest = Duration(minutes: 10), away = Duration(minutes: 1), gone = Duration(seconds: 30);

  /// What is in memory, and how it is let go.
  final _open = <Object, Future<void> Function()>{};
  Timer? _timer;
  var _attached = false, _inBackground = false, _wanted = false, _freeWhenDone = false;
  var _busy = 0;
  Completer<void>? _quiet;

  /// Ends the answer that is being written.
  Future<void> Function()? stop;

  /// An answer is being written.
  bool get busy => _busy > 0;

  /// Somebody is in the chat, and the phone has to answer.
  bool get wanted => _wanted;
  set wanted(bool now) {
    if (now == _wanted) return;
    _wanted = now;
    if (now) _freeWhenDone = false;
    _arm();
  }

  /// [model] is in memory now, or was used again; [free] lets it go. [keep]: somebody opened it by hand, to use it in a moment.
  void opened(Object model, Future<void> Function() free, {Duration? keep}) {
    if (!_attached) {
      WidgetsBinding.instance.addObserver(this);
      _attached = true;
    }
    _open[model] = free;
    _arm(keep);
  }

  void closed(Object model) {
    _open.remove(model);
    if (_open.isEmpty) _timer?.cancel();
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
    _quiet?.complete();
    _quiet = null;
    if (_freeWhenDone) {
      unawaited(_free());
    } else {
      _arm();
    }
  }

  /// Ends the running answer and waits for it: a model must not be closed while it writes.
  Future<void> quiet() async {
    if (_busy == 0) return;
    unawaited(stop?.call());
    await (_quiet ??= Completer<void>()).future.timeout(const Duration(seconds: 8), onTimeout: () {});
  }

  void _arm([Duration? keep]) {
    _timer?.cancel();
    if (_open.isEmpty || _busy > 0) return;
    _timer = Timer(_inBackground ? gone : _wanted ? rest : keep ?? away, () => unawaited(_free()));
  }

  /// Lets go of everything but the model that is about to be opened (it is not among them yet).
  Future<void> freeOthers() async {
    final all = _open.values.toList();
    _open.clear();
    for (final free in all) {
      try {
        await free();
      } catch (e) {
        debugPrint('[ai] a model was not let go: $e');
      }
    }
  }

  Future<void> _free() async {
    if (_busy > 0) {
      _freeWhenDone = true;
      return;
    }
    _freeWhenDone = false;
    _timer?.cancel();
    final all = _open.values.toList();
    _open.clear();
    if (all.isNotEmpty) debugPrint('[ai] models let go: ${_inBackground ? 'the app was left' : _wanted ? 'nothing asked for a while' : 'the chat was left'}');
    for (final free in all) {
      try {
        await free();
      } catch (e) {
        debugPrint('[ai] a model was not let go: $e');
      }
    }
  }

  @override
  void didHaveMemoryPressure() {
    if (_inBackground || !_wanted) unawaited(_free());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final before = _inBackground;
    switch (state) {
      case AppLifecycleState.paused || AppLifecycleState.hidden:
        _inBackground = true;
      case AppLifecycleState.resumed:
        _inBackground = false;
        _freeWhenDone = false;
      case AppLifecycleState.inactive || AppLifecycleState.detached:
        return;
    }
    if (_inBackground != before) _arm();
  }
}
