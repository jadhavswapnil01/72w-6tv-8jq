// lib/features/dev/dev_access.dart
//
// What this account sees that others do not: the developer section, and things that are not finished yet. The server says
// so (`/v2/me/flags`). What it said last stays on the phone, so nothing comes and goes while there is no internet; signing
// out forgets it.
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ai/assistant/chat_v2_api.dart';

class DevAccess {
  DevAccess._();

  static final instance = DevAccess._();
  static const _keptSection = 'dev_section', _keptOn = 'dev_switches';

  /// Whether Settings has the developer section.
  final ValueNotifier<bool> shown = ValueNotifier(false);

  /// The unfinished things that are switched on for this account, by their names on the server (switches.py).
  final ValueNotifier<Set<String>> on = ValueNotifier(const {});
  DateTime? _asked;

  bool has(String name) => on.value.contains(name);

  /// What the server said last.
  Future<void> restore() async {
    final prefs = await SharedPreferences.getInstance();
    if (_asked == null) _take(prefs.getBool(_keptSection) ?? false, prefs.getStringList(_keptOn) ?? const []);
  }

  /// Asks again when that is a while ago, or [now].
  Future<void> refresh({bool now = false}) async {
    final time = DateTime.now();
    if (!now && _asked != null && time.difference(_asked!) < const Duration(minutes: 10)) return;
    try {
      await restore();
      _asked = time;
      final flags = await ChatV2Api.instance.send('GET', '/v2/me/flags');
      if (flags is! Map) return;
      _take(flags['dev'] == true, [for (final name in flags['on'] as List? ?? const []) '$name']);
      final prefs = await SharedPreferences.getInstance();
      await (shown.value ? prefs.setBool(_keptSection, true) : prefs.remove(_keptSection));
      await (on.value.isEmpty ? prefs.remove(_keptOn) : prefs.setStringList(_keptOn, [...on.value]));
    } catch (e) {
      _asked = null; // no internet: what is known stays, and the next visit asks again
      debugPrint('[dev] $e');
    }
  }

  void _take(bool section, List<String> names) {
    shown.value = section;
    if (!setEquals(on.value, names.toSet())) on.value = names.toSet();
  }

  Future<void> clear() async {
    _asked = null;
    _take(false, const []);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keptSection);
    await prefs.remove(_keptOn);
  }
}

/// Something that is not finished yet: only those have it for whom [name] is switched on, the others see [instead].
class DevSwitch extends StatelessWidget {
  const DevSwitch(this.name, {super.key, required this.child, this.instead = const SizedBox.shrink()});

  final String name;
  final Widget child, instead;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: DevAccess.instance.on,
    builder: (context, on, _) => on.contains(name) ? child : instead,
  );
}
