import 'dart:async';
import 'package:flutter/painting.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ai/engine/active_model.dart';
import '../ai/models/download_policy.dart';
import '../ai/models/model_download_manager.dart';
import 'storage_usage.dart' as usage;
import 'storage_usage.dart' show StorageReport;

/// What the settings screens read and change on the phone (a fake in tests).
abstract interface class SettingsDevice {
  Future<TrackingPrefs> trackingPrefs();
  Future<void> setTrackingPrefs(TrackingPrefs prefs);
  Future<void> setProtection(bool on, {required bool scanner});
  Future<void> setScanner(bool on);
  Future<bool> notificationsAllowed();
  Future<void> openNotificationSettings();
  Future<StorageReport> storage();

  /// Deletes temporary files; the bytes freed.
  Future<int> clearCache();
  Future<DeviceStats> deviceStats();
  Future<bool> wifiOnlyDownloads();
  Future<void> setWifiOnlyDownloads(bool on);

  /// "1.4.0 (12)".
  Future<String> appVersion();

  /// The offline model's name; null when none is set up.
  Future<String?> offlineModel();
}

class PhoneSettingsDevice implements SettingsDevice {
  const PhoneSettingsDevice();

  @override
  Future<TrackingPrefs> trackingPrefs() => SaarthiCore.getTrackingPrefs();

  @override
  Future<void> setTrackingPrefs(TrackingPrefs prefs) =>
      SaarthiCore.setTrackingPrefs(prefs);

  @override
  Future<void> setProtection(bool on, {required bool scanner}) => on
      ? SaarthiCore.startGuardian(scanner: scanner)
      : SaarthiCore.stopGuardian();

  @override
  Future<void> setScanner(bool on) => SaarthiCore.setScannerEnabled(on);

  @override
  Future<bool> notificationsAllowed() => Permission.notification.isGranted;

  @override
  Future<void> openNotificationSettings() =>
      SaarthiCore.openSystemSettings(SystemSetting.notifications);

  @override
  Future<StorageReport> storage() async =>
      usage.measureStorage(await usage.StorageLocations.current());

  @override
  Future<int> clearCache() async {
    PaintingBinding.instance.imageCache.clear();
    return usage.clearCache(await usage.StorageLocations.current());
  }

  @override
  Future<DeviceStats> deviceStats() => SaarthiCore.getDeviceStats();

  @override
  Future<bool> wifiOnlyDownloads() async =>
      (await SharedPreferences.getInstance()).getBool(wifiOnlyDownloadsKey) ??
      false;

  @override
  Future<void> setWifiOnlyDownloads(bool on) async {
    await (await SharedPreferences.getInstance()).setBool(
      wifiOnlyDownloadsKey,
      on,
    );
    unawaited(ModelDownloadManager.instance.applyNetworkPolicy());
  }

  @override
  Future<String> appVersion() async {
    final info = await PackageInfo.fromPlatform();
    return info.buildNumber.isEmpty
        ? info.version
        : '${info.version} (${info.buildNumber})';
  }

  @override
  Future<String?> offlineModel() async {
    await ActiveModel.instance.restore();
    return ActiveModel.instance.state.value.entry?.displayName;
  }
}
