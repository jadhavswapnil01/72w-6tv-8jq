import 'package:saarthi_core/saarthi_core.dart';
import 'package:tourist_safety/features/settings/settings_device.dart';
import 'package:tourist_safety/features/settings/storage_usage.dart';

DeviceStats stats({bool dataSaver = false}) => DeviceStats(
    totalRamBytes: 6e9.toInt(), availRamBytes: 2e9.toInt(), totalStorageBytes: 128e9.toInt(), freeStorageBytes: 20e9.toInt(),
    batteryPercent: 80, charging: false, powerSave: false, dataSaver: dataSaver, sdkInt: 31, manufacturer: 'Xiaomi',
    model: 'POCO X3', bleSupported: true, bleExtendedAdvertising: true, bleCodedPhy: true, bleMaxAdvertisingDataLength: 1650);

class FakeSettingsDevice implements SettingsDevice {
  TrackingPrefs prefs = TrackingPrefs(mode: TrackingMode.balanced, distanceMultiplier: 1, stalenessMultiplier: 1);
  final saved = <TrackingPrefs>[];
  final protection = <bool>[];
  final scanner = <bool>[];
  bool notifications = true;
  int openedNotifications = 0;
  bool wifiOnly = false;
  bool dataSaver = false;
  int cleared = 0;
  String? model = 'LFM2.5 230M';
  StorageReport report = const StorageReport([
    StoragePart('assistant', 'Offline assistant', 340000000),
    StoragePart('guides', 'City guides', 3400000),
    StoragePart('voice', 'Voice messages', 30000),
    StoragePart('photos', 'Profile photo', 70000),
    StoragePart('data', 'Chats, alerts and settings', 200000),
    StoragePart('cache', 'Cache', 7000000),
  ]);

  @override
  Future<TrackingPrefs> trackingPrefs() async => prefs;

  @override
  Future<void> setTrackingPrefs(TrackingPrefs p) async {
    prefs = p;
    saved.add(p);
  }

  @override
  Future<void> setProtection(bool on, {required bool scanner}) async => protection.add(on);

  @override
  Future<void> setScanner(bool on) async => scanner.add(on);

  @override
  Future<bool> notificationsAllowed() async => notifications;

  @override
  Future<void> openNotificationSettings() async => openedNotifications++;

  @override
  Future<StorageReport> storage() async => report;

  @override
  Future<int> clearCache() async {
    cleared++;
    final freed = report.parts.firstWhere((p) => p.id == 'cache').bytes;
    report = StorageReport([for (final p in report.parts) p.id == 'cache' ? StoragePart(p.id, p.label, 0) : p]);
    return freed;
  }

  @override
  Future<DeviceStats> deviceStats() async => stats(dataSaver: dataSaver);

  @override
  Future<bool> wifiOnlyDownloads() async => wifiOnly;

  @override
  Future<void> setWifiOnlyDownloads(bool on) async => wifiOnly = on;

  @override
  Future<String> appVersion() async => '1.2.3 (45)';

  @override
  Future<String?> offlineModel() async => model;
}
