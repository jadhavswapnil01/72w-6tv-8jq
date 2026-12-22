// lib/core/location/location_capabilities.dart
import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/guardian/guardian_providers.dart';

enum SaverReason { user, powerSave, lowBattery }

/// What limits the phone's position accuracy right now, read from the native core (one source of
/// truth for "battery saver", permissions and Play services). Not part of the Pigeon API on purpose:
/// it is a plain MethodChannel (`saarthi_core/location`), move it into messages.dart when convenient.
@immutable
class LocationCapabilities {
  const LocationCapabilities({
    required this.fine,
    required this.coarse,
    required this.approximateOnly,
    required this.locationOn,
    required this.playServices,
    required this.powerSave,
    required this.charging,
    required this.batteryPct,
    required this.chosenMode,
    required this.effectiveMode,
    required this.saverReason,
    required this.cellsKnown,
    required this.wifiKnown,
    required this.shareCellData,
  });

  /// Neutral value used when the native side cannot answer: shows no warnings.
  static const unknown = LocationCapabilities(
    fine: true,
    coarse: true,
    approximateOnly: false,
    locationOn: true,
    playServices: true,
    powerSave: false,
    charging: false,
    batteryPct: -1,
    chosenMode: 'balanced',
    effectiveMode: 'balanced',
    saverReason: null,
    cellsKnown: 0,
    wifiKnown: 0,
    shareCellData: false,
  );

  factory LocationCapabilities.fromMap(Map<Object?, Object?> m) {
    bool b(String k, bool d) => m[k] is bool ? m[k]! as bool : d;
    int i(String k, int d) => m[k] is num ? (m[k]! as num).toInt() : d;
    String s(String k, String d) => m[k] is String ? m[k]! as String : d;
    return LocationCapabilities(
      fine: b('fine', true),
      coarse: b('coarse', true),
      approximateOnly: b('approximateOnly', false),
      locationOn: b('locationOn', true),
      playServices: b('playServices', true),
      powerSave: b('powerSave', false),
      charging: b('charging', false),
      batteryPct: i('batteryPct', -1),
      chosenMode: s('chosenMode', 'balanced'),
      effectiveMode: s('effectiveMode', 'balanced'),
      saverReason: switch (m['saverReason']) {
        'user' => SaverReason.user,
        'powerSave' => SaverReason.powerSave,
        'lowBattery' => SaverReason.lowBattery,
        _ => null,
      },
      cellsKnown: i('cellsKnown', 0),
      wifiKnown: i('wifiKnown', 0),
      shareCellData: b('shareCellData', false),
    );
  }

  final bool fine;
  final bool coarse;

  /// Android 12+: the user allowed approximate location only.
  final bool approximateOnly;
  final bool locationOn;
  final bool playServices;
  final bool powerSave;
  final bool charging;
  final int batteryPct;
  final String chosenMode;
  final String effectiveMode;
  final SaverReason? saverReason;
  final int cellsKnown;
  final int wifiKnown;
  final bool shareCellData;

  bool get saverOn => effectiveMode == 'batterySaver';

  /// Saver was switched on by the phone (low battery, system power saver), not chosen.
  bool get saverIsAutomatic => saverOn && (saverReason == SaverReason.powerSave || saverReason == SaverReason.lowBattery);
}

abstract final class LocationCaps {
  static const _channel = MethodChannel('saarthi_core/location');

  static Future<LocationCapabilities> read() async {
    try {
      final m = await _channel.invokeMapMethod<Object?, Object?>('capabilities');
      return m == null ? LocationCapabilities.unknown : LocationCapabilities.fromMap(m);
    } on PlatformException catch (e) {
      debugPrint('[location] capabilities: $e');
    } on MissingPluginException {
      // Not on Android, or a test.
    }
    return LocationCapabilities.unknown;
  }

  /// Opt in or out of sharing anonymous cell-tower fixes with Saarthi's directory.
  static Future<void> setShareCellData(bool on) async {
    try {
      await _channel.invokeMethod<void>('setShareCellData', on);
    } catch (e) {
      debugPrint('[location] setShareCellData: $e');
    }
  }

  /// Hands a position the app found to the guardian, which keeps it when it is the best one: it teaches the cell
  /// and Wi-Fi maps and, with [refresh], the score is judged again at once.
  static Future<void> injectFix({
    required double lat,
    required double lon,
    double? accuracyM,
    DateTime? at,
    bool refresh = true,
  }) async {
    try {
      await _channel.invokeMethod<void>('injectFix', {
        'lat': lat,
        'lon': lon,
        'accuracyM': accuracyM,
        'atMs': at?.millisecondsSinceEpoch,
        'refresh': refresh,
      });
    } catch (e) {
      debugPrint('[location] injectFix: $e');
    }
  }
}

/// Plugged in or not: a reason to read the capabilities again.
final batteryStateProvider = StreamProvider.autoDispose<BatteryState>((ref) => Battery().onBatteryStateChanged);

/// Re-read whenever the guardian's status or score changes (location switched, power saver toggled,
/// a new position) or the battery state does.
final locationCapabilitiesProvider = FutureProvider.autoDispose<LocationCapabilities>((ref) async {
  ref.watch(guardianStatusProvider);
  ref.watch(safetyScoreProvider);
  ref.watch(batteryStateProvider);
  return LocationCaps.read();
});
