import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// True while the app is on screen: unknown (starting up) and inactive (a system sheet over
/// the app) count as on screen; hidden, paused and detached do not.
class AppForeground extends ValueNotifier<bool> with WidgetsBindingObserver {
  AppForeground()
    : super(_isForeground(WidgetsBinding.instance.lifecycleState)) {
    WidgetsBinding.instance.addObserver(this);
  }

  static bool _isForeground(AppLifecycleState? s) =>
      s == null ||
      s == AppLifecycleState.resumed ||
      s == AppLifecycleState.inactive;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      value = _isForeground(state);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}

/// True while [tab] is the tab on screen and the app is in the foreground.
///
/// Tabs are kept alive when hidden; a tab uses this to stop work no one can see
/// (the map's location dot and its refresh timer).
class TabActivity extends ValueNotifier<bool> {
  TabActivity({required this.tab, required ValueListenable<int> current})
    : _current = current,
      super(false) {
    _current.addListener(_update);
    _app.addListener(_update);
    _update();
  }

  final int tab;
  final ValueListenable<int> _current;
  final _app = AppForeground();

  void _update() => value = _app.value && _current.value == tab;

  @override
  void dispose() {
    _current.removeListener(_update);
    _app
      ..removeListener(_update)
      ..dispose();
    super.dispose();
  }
}
