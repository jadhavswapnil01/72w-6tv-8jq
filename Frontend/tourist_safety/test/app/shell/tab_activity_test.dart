import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/app/shell/shell_tabs.dart';
import 'package:tourist_safety/app/shell/tab_activity.dart';

void main() {
  testWidgets('a tab is active only while it is the one showing', (t) async {
    final current = ValueNotifier<int>(ShellTabs.home);
    final map = TabActivity(tab: ShellTabs.map, current: current);
    addTearDown(map.dispose);
    expect(map.value, isFalse);
    current.value = ShellTabs.map;
    expect(map.value, isTrue);
    current.value = ShellTabs.groups;
    expect(map.value, isFalse);
  });

  testWidgets('with the app in the background no tab is active, and it comes back with the app', (t) async {
    final current = ValueNotifier<int>(ShellTabs.map);
    final map = TabActivity(tab: ShellTabs.map, current: current);
    addTearDown(map.dispose);
    final seen = <bool>[];
    map.addListener(() => seen.add(map.value));
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive); // the notification shade
    expect(map.value, isTrue);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(map.value, isFalse);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(map.value, isTrue);
    expect(seen, [false, true], reason: 'one change each way, not one per lifecycle step');
  });

  testWidgets('once disposed it stops listening', (t) async {
    final current = _Probe(ShellTabs.home);
    TabActivity(tab: ShellTabs.map, current: current).dispose();
    expect(current.listening, isFalse);
  });

  testWidgets('the app counts as in the foreground until it goes to the background', (t) async {
    final app = AppForeground();
    addTearDown(app.dispose);
    expect(app.value, isTrue);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(app.value, isTrue);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    expect(app.value, isFalse);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(app.value, isTrue);
  });
}

/// A notifier that can say whether anyone still listens.
class _Probe extends ValueNotifier<int> {
  _Probe(super.value);

  bool get listening => hasListeners;
}
