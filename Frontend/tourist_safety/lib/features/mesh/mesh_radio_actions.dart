import 'package:flutter/foundation.dart';

import '../../core/device/bluetooth.dart' as bt;
import '../../core/permissions/permission_orchestrator.dart';
import '../../core/permissions/system_permissions.dart';
import '../guardian/guardian_session.dart';
import 'mesh_radio_status.dart';
import 'mesh_source.dart';

/// Asks for what listening needs (a dialog, or the app's settings once it was blocked), then
/// restarts protection so it picks up what is now allowed.
Future<void> allowNearby() async {
  final report = await permissions.report(Feature.mesh);
  final need = report.required.firstWhere((n) => report.states[n] != NeedState.granted, orElse: () => Need.nearby);
  await permissions.fix(Feature.mesh, need);
  await reapplyGuardian();
}

/// Does what the card's or header's button says. [openFix] opens the protection setup screen.
Future<void> runMeshRadioAction(
  MeshRadioAction action, {
  required MeshSource source,
  required VoidCallback openFix,
}) async {
  try {
    switch (action) {
      case MeshRadioAction.none:
        return;
      case MeshRadioAction.allow:
        await allowNearby();
      case MeshRadioAction.turnOnBluetooth:
        await source.turnOnBluetooth();
      case MeshRadioAction.resume:
        await source.setScanner(true);
      case MeshRadioAction.pause:
        await source.setScanner(false);
      case MeshRadioAction.setUpProtection:
        openFix();
      case MeshRadioAction.fix:
        openFix();
    }
  } catch (e) {
    debugPrint('[mesh] action $action failed: $e');
  }
}

/// The fix for a problem with the user's own SOS relay (see [sosRelayFixLabel]).
Future<void> fixSosRelay(SosRelay relay) async {
  try {
    switch (relay) {
      case SosRelay.bluetoothOff:
        await bt.turnOnBluetooth();
      case SosRelay.permission:
        await allowNearby();
      case SosRelay.serviceBlocked:
        await reapplyGuardian();
      case SosRelay.notAdvertising:
        await reapplyGuardian();
      default:
        break;
    }
  } catch (e) {
    debugPrint('[sos] relay fix failed: $e');
  }
}
