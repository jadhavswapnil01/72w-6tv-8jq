import 'package:android_intent_plus/android_intent.dart';
import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:saarthi_core/saarthi_core.dart';

/// Whether Bluetooth is on (the SOS relay needs it). True when it cannot be read, so the app
/// never nags about something it does not know.
Future<bool> bluetoothOn() async {
  try {
    return await Permission.bluetooth.serviceStatus.isEnabled;
  } catch (e) {
    debugPrint('[bluetooth] state unknown: $e');
    return true;
  }
}

/// Android's own "turn on Bluetooth?" prompt (one tap to allow); the Bluetooth settings screen
/// when the prompt cannot be shown.
Future<void> turnOnBluetooth() async {
  try {
    if (await Permission.bluetoothConnect.request().isGranted) {
      await const AndroidIntent(action: 'android.bluetooth.adapter.action.REQUEST_ENABLE').launch();
      return;
    }
  } catch (e) {
    debugPrint('[bluetooth] enable prompt failed: $e');
  }
  try {
    await SaarthiCore.openSystemSettings(SystemSetting.bluetooth);
  } catch (e) {
    debugPrint('[bluetooth] settings failed: $e');
  }
}
