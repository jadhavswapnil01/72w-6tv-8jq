import 'package:android_intent_plus/android_intent.dart';
import 'package:flutter/foundation.dart';

/// One screen to try: a component (package and class) or a plain action.
class OemIntent {
  const OemIntent.component(this.package, this.component) : action = null;
  const OemIntent.action(this.action) : package = null, component = null;

  final String? package;
  final String? component;
  final String? action;

  @override
  bool operator ==(Object other) =>
      other is OemIntent && other.package == package && other.component == component && other.action == action;

  @override
  int get hashCode => Object.hash(package, component, action);

  @override
  String toString() => action ?? '$package/$component';
}

/// Settings of the phone maker that let an app start in the background, most specific first; every list ends with
/// the app's own details page, which always exists.
List<OemIntent> oemBackgroundIntents(String manufacturer) {
  final m = manufacturer.trim().toLowerCase();
  final specific = switch (m) {
    'xiaomi' || 'poco' || 'redmi' => const [
      OemIntent.component('com.miui.securitycenter', 'com.miui.permcenter.autostart.AutoStartManagementActivity'),
      OemIntent.component('com.miui.powerkeeper', 'com.miui.powerkeeper.ui.HiddenAppsConfigActivity'),
    ],
    'oppo' || 'realme' || 'oneplus' => const [
      OemIntent.component('com.coloros.safecenter', 'com.coloros.safecenter.startupapp.StartupAppListActivity'),
      OemIntent.component('com.coloros.safecenter', 'com.coloros.safecenter.permission.startup.StartupAppListActivity'),
      OemIntent.component('com.oplus.safecenter', 'com.oplus.safecenter.permission.startup.StartupAppListActivity'),
      OemIntent.component('com.oppo.safe', 'com.oppo.safe.permission.startup.StartupAppListActivity'),
    ],
    'vivo' || 'iqoo' => const [
      OemIntent.component('com.vivo.permissionmanager', 'com.vivo.permissionmanager.activity.BgStartUpManagerActivity'),
      OemIntent.component('com.iqoo.secure', 'com.iqoo.secure.ui.phoneoptimize.AddWhiteListActivity'),
    ],
    'huawei' || 'honor' => const [
      OemIntent.component('com.huawei.systemmanager', 'com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity'),
      OemIntent.component('com.hihonor.systemmanager', 'com.hihonor.systemmanager.startupmgr.ui.StartupNormalAppListActivity'),
    ],
    'samsung' => const [OemIntent.component('com.samsung.android.lool', 'com.samsung.android.sm.battery.ui.BatteryActivity')],
    _ => const <OemIntent>[],
  };
  return [...specific, const OemIntent.action('android.settings.APPLICATION_DETAILS_SETTINGS')];
}

/// Opens the first of [oemBackgroundIntents] that exists on this phone; true when one opened.
Future<bool> openOemBackground(String manufacturer, String appPackage) async {
  for (final i in oemBackgroundIntents(manufacturer)) {
    try {
      final intent = i.action != null
          ? AndroidIntent(action: i.action!, data: 'package:$appPackage')
          : AndroidIntent(package: i.package, componentName: i.component);
      if (await intent.canResolveActivity() ?? false) {
        await intent.launch();
        return true;
      }
    } catch (e) {
      debugPrint('[oem] $i: $e');
    }
  }
  return false;
}
