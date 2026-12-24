// lib/core/net/wifi_only.dart
//
// Settings > Storage & data > "Download on Wi-Fi only", for everything Saarthi downloads: offline models, guides with their pictures and
// app updates. Off unless they turn it on. The system downloader is told the rule, so what already waits or runs follows it too.
import 'package:background_downloader/background_downloader.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'connectivity_service.dart';

abstract final class WifiOnly {
  static const _key = 'downloads_on_wifi';
  static bool _on = false;

  static Future<bool> read() async => _on = (await SharedPreferences.getInstance()).getBool(_key) ?? false;

  static Future<void> save(bool on) async {
    await (await SharedPreferences.getInstance()).setBool(_key, _on = on);
    await apply();
  }

  /// Something waits because of the rule just now: there is internet, but no Wi-Fi.
  static bool get holds {
    if (!_on) return false;
    final net = ConnectivityService.instance.current;
    return !net.offline && net.transport != Transport.wifi && net.transport != Transport.ethernet;
  }

  /// Why a download does not go on.
  static String get waiting => holds ? 'Waiting for Wi-Fi' : 'Waiting for a connection';

  /// Puts the rule in force. [free]: an update they cannot go on without is on its way; only downloads that were started to wait do.
  /// With the phone's own Data Saver on, those wait as well.
  static Future<void> apply({bool free = false}) async {
    final on = await read(), saver = (await SaarthiCore.getDeviceStats()).dataSaver;
    await FileDownloader().requireWiFi(switch (on && !free) {
      true => RequireWiFi.forAllTasks,
      _ => on || saver ? RequireWiFi.asSetByTask : RequireWiFi.forNoTasks,
    });
  }
}
