import '../../features/location/location_switch.dart';
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:saarthi_core/saarthi_core.dart';

import '../../features/onboarding/oem_background.dart';
import '../storage/prefs_string_store.dart';
import 'permission_orchestrator.dart';

/// The app's orchestrator over the real device.
final PermissionOrchestrator permissions = PermissionOrchestrator(platform: SystemPermissions(), store: PrefsStringStore());

/// [PermissionPlatform] on Android: permission_handler for permissions and switches, the
/// native core for the device profile and system screens (battery, OEM autostart, ...).
class SystemPermissions implements PermissionPlatform {
  DeviceProfile? _device;

  @override
  Future<DeviceProfile> device() async {
    if (_device case final d?) return d;
    try {
      final stats = await SaarthiCore.getDeviceStats();
      return _device = DeviceProfile(sdkInt: stats.sdkInt, manufacturer: stats.manufacturer);
    } catch (e) {
      debugPrint('[permissions] device profile unavailable: $e');
      return const DeviceProfile(sdkInt: 26, manufacturer: '');
    }
  }

  @override
  Future<NeedState> state(Need need) async => switch (need) {
        Need.notifications => _of(await Permission.notification.status),
        Need.location => _of(await Permission.locationWhenInUse.status),
        Need.locationServices =>
          await Permission.location.serviceStatus.isEnabled ? NeedState.granted : NeedState.denied,
        Need.activity => _of(await Permission.activityRecognition.status),
        Need.nearby => _all([
            await Permission.bluetoothScan.status,
            await Permission.bluetoothAdvertise.status,
            await Permission.bluetoothConnect.status,
          ]),
        Need.backgroundLocation => _of(await Permission.locationAlways.status),
        Need.batteryOptimization => _of(await Permission.ignoreBatteryOptimizations.status),
        Need.autostart => NeedState.unchecked,
      };

  @override
  Future<void> request(List<Need> needs) async {
    final asked = [for (final n in needs) ..._permissionsOf(n)];
    if (asked.isEmpty) return;
    final result = await asked.request();
    debugPrint('[permissions] ${result.map((p, s) => MapEntry(p.toString(), s.name))}');
  }

  @override
  Future<bool> openSettings(Need need) async {
    if (need == Need.autostart) {
      // The maker's own screen first, in the order that maker uses; the native list is the fallback.
      if (await openOemBackground((await device()).manufacturer, 'com.example.untitled4')) return true;
    }
    return _openNative(need);
  }

  Future<bool> _openNative(Need need) => SaarthiCore.openSystemSettings(switch (need) {
        Need.batteryOptimization => SystemSetting.batteryOptimization,
        Need.autostart => SystemSetting.autostart,
        Need.locationServices => SystemSetting.location,
        Need.notifications => SystemSetting.notifications,
        _ => SystemSetting.appDetails,
      });

  /// The system's one-tap "Turn on location" dialog over the app (Task 13).
  @override
  Future<bool> promptDeviceLocation() => LocationSwitch.instance.turnOn();

  static List<Permission> _permissionsOf(Need need) => switch (need) {
        Need.notifications => [Permission.notification],
        Need.location => [Permission.locationWhenInUse],
        Need.activity => [Permission.activityRecognition],
        Need.nearby => [Permission.bluetoothScan, Permission.bluetoothAdvertise, Permission.bluetoothConnect],
        Need.backgroundLocation => [Permission.locationAlways],
        Need.locationServices || Need.batteryOptimization || Need.autostart => const [],
      };

  static NeedState _of(PermissionStatus s) => switch (s) {
        PermissionStatus.granted || PermissionStatus.limited || PermissionStatus.provisional => NeedState.granted,
        PermissionStatus.permanentlyDenied || PermissionStatus.restricted => NeedState.blocked,
        PermissionStatus.denied => NeedState.denied,
      };

  static NeedState _all(List<PermissionStatus> all) {
    final states = all.map(_of).toList();
    if (states.every((s) => s == NeedState.granted)) return NeedState.granted;
    if (states.contains(NeedState.blocked)) return NeedState.blocked;
    return NeedState.denied;
  }
}
