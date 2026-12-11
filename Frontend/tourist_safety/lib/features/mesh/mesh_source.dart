import 'package:saarthi_core/saarthi_core.dart';

import '../../core/device/bluetooth.dart' as bt;

/// What the mesh screens read and change, so they can be tested without a phone.
class MeshSource {
  MeshSource({
    required this.load,
    required this.updates,
    required this.here,
    required this.status,
    required this.setVisible,
    required this.setScanner,
    required this.stopRelaying,
    this.bluetoothOn = _on,
    this.turnOnBluetooth = _nothing,
    DateTime Function()? now,
  }) : now = now ?? DateTime.now;

  static Future<bool> _on() async => true;
  static Future<void> _nothing() async {}

  final Future<MeshInfo> Function() load;
  final Stream<MeshInfo> updates;

  /// This phone's last position (the guardian's estimate), for distances to group members.
  final Future<({double lat, double lon})?> Function() here;
  final Future<GuardianStatus> Function() status;

  /// While a mesh screen is in front, the scanner runs at full speed.
  final Future<void> Function(bool visible) setVisible;
  final Future<void> Function(bool enabled) setScanner;
  final Future<void> Function(String sid) stopRelaying;

  /// Bluetooth on or off: an SOS is heard and passed on only while it is on.
  final Future<bool> Function() bluetoothOn;

  /// Asks Android to turn Bluetooth on.
  final Future<void> Function() turnOnBluetooth;
  final DateTime Function() now;

  static final MeshSource device = MeshSource(
    load: SaarthiCore.getMeshState,
    updates: SaarthiCore.events.where((e) => e.mesh != null).map((e) => e.mesh!),
    here: () async {
      final e = await SaarthiCore.getLastEstimate();
      return e == null ? null : (lat: e.lat, lon: e.lon);
    },
    status: SaarthiCore.getStatus,
    setVisible: SaarthiCore.setMeshScreenVisible,
    setScanner: SaarthiCore.setScannerEnabled,
    stopRelaying: SaarthiCore.stopRelaying,
    bluetoothOn: bt.bluetoothOn,
    turnOnBluetooth: bt.turnOnBluetooth,
  );
}
