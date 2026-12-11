import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/net/connectivity_service.dart';

/// Developer switches (spec §5.10): stored here, mirrored to the native core (which keeps its own copy
/// so the guardian honours them without Dart), and applied to the app's connectivity at once.
class DevFlagsService {
  DevFlagsService._();

  @visibleForTesting
  DevFlagsService.forTest();

  static final DevFlagsService instance = DevFlagsService._();

  static const _key = 'dev_flags_v1';

  static DevFlags get allOff =>
      DevFlags(actOffline: false, courierMode: false, connectionlessOnly: false, radioOverlay: false);

  final ValueNotifier<DevFlags> _flags = ValueNotifier(allOff);

  ValueListenable<DevFlags> get flags => _flags;

  DevFlags get current => _flags.value;

  /// Reads the stored switches and applies them; call once at start-up, before chat starts.
  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final f = _decode(prefs.getString(_key));
    _apply(f);
    await _mirror(f);
  }

  Future<void> set(DevFlags f) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode({
        'actOffline': f.actOffline,
        'courierMode': f.courierMode,
        'connectionlessOnly': f.connectionlessOnly,
        'radioOverlay': f.radioOverlay,
      }),
    );
    _apply(f);
    await _mirror(f);
  }

  void _apply(DevFlags f) {
    _flags.value = f;
    ConnectivityService.instance.forcedOffline = f.actOffline;
  }

  Future<void> _mirror(DevFlags f) async {
    try {
      await SaarthiCore.setDevFlags(f);
    } catch (e) {
      debugPrint('[dev] native flags not applied: $e'); // no native core (tests, desktop)
    }
  }

  static DevFlags _decode(String? raw) {
    if (raw == null) return allOff;
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      bool b(String k) => m[k] == true;
      return DevFlags(
        actOffline: b('actOffline'),
        courierMode: b('courierMode'),
        connectionlessOnly: b('connectionlessOnly'),
        radioOverlay: b('radioOverlay'),
      );
    } catch (_) {
      return allOff;
    }
  }
}
