import 'package:saarthi_core/saarthi_core.dart';

/// Whether this phone's own SOS can really be heard by phones nearby, from what the radios report.
enum SosRelay { unknown, starting, ok, notSetUp, unsupported, bluetoothOff, permission, serviceBlocked, notAdvertising }

/// [justStarted]: the SOS went out a moment ago and the radios may still be starting.
SosRelay sosRelayOf(MeshInfo i, {bool justStarted = false}) {
  if (!i.hasIdentity) return SosRelay.notSetUp;
  if (!i.bleSupported) return SosRelay.unsupported;
  if (!i.bluetoothOn) return SosRelay.bluetoothOff;
  if (!i.advertisePermitted) return SosRelay.permission;
  if (i.advertising) return SosRelay.ok;
  if (justStarted && !i.advertiseFailed) return SosRelay.starting;
  if (!i.serviceRunning && i.blockedReason != null) return SosRelay.serviceBlocked;
  return SosRelay.notAdvertising;
}

/// What is wrong, in plain words; null when nothing is (or it is still starting).
String? sosRelayProblem(SosRelay r) => switch (r) {
      SosRelay.bluetoothOff => 'Bluetooth is off, so phones nearby cannot hear your SOS',
      SosRelay.permission => 'Nearby devices is not allowed, so phones nearby cannot hear your SOS',
      SosRelay.serviceBlocked => 'Saarthi protection could not start, so phones nearby cannot hear your SOS',
      SosRelay.notAdvertising => 'Bluetooth is not sending your SOS',
      SosRelay.unsupported => 'This phone cannot send an SOS over Bluetooth',
      SosRelay.notSetUp => 'Bluetooth SOS is not set up on this phone',
      SosRelay.unknown || SosRelay.starting || SosRelay.ok => null,
    };

String? sosRelayFixLabel(SosRelay r) => switch (r) {
      SosRelay.bluetoothOff => 'Turn on Bluetooth',
      SosRelay.permission => 'Allow nearby devices',
      SosRelay.serviceBlocked || SosRelay.notAdvertising => 'Restart protection',
      _ => null,
    };

/// SOS from other people, heard nearby and still on.
int nearbySosCount(MeshInfo i) => i.sessions
    .where((s) => !s.own && (s.state == MeshSessionState.active || s.state == MeshSessionState.acked))
    .length;

enum MeshRadioAction { none, allow, turnOnBluetooth, setUpProtection, resume, pause, fix }

/// What the "SOS nearby" card and the mesh screen header say about listening.
class MeshRadioStatus {
  const MeshRadioStatus(this.title, this.body, {this.ok = false, this.action = MeshRadioAction.none, this.actionLabel});

  final String title;
  final String body;

  /// Listening and nothing wrong.
  final bool ok;
  final MeshRadioAction action;
  final String? actionLabel;
}

MeshRadioStatus meshRadioStatus(MeshInfo i, GuardianStatus? g) {
  if (!i.hasIdentity) {
    return const MeshRadioStatus('Not set up yet', 'Connect to the internet once while signed in.');
  }
  if (!i.bleSupported) {
    return const MeshRadioStatus('Bluetooth SOS not available', 'This phone cannot hear or pass on an SOS over Bluetooth.');
  }
  if (!i.scanPermitted) {
    return const MeshRadioStatus(
      'Allow nearby devices',
      'Saarthi needs Nearby devices (Location on Android 11 and older) to hear an SOS from phones around you.',
      action: MeshRadioAction.allow,
      actionLabel: 'Allow',
    );
  }
  if (!i.bluetoothOn) {
    return const MeshRadioStatus(
      'Bluetooth is off',
      'Turn it on so your phone can hear and pass on an SOS from phones nearby, even without internet.',
      action: MeshRadioAction.turnOnBluetooth,
      actionLabel: 'Turn on',
    );
  }
  if (g != null && !g.running) {
    return MeshRadioStatus(
      'Protection is off',
      g.blockedReason ?? 'Turn on Saarthi protection to hear SOS nearby.',
      action: MeshRadioAction.setUpProtection,
      actionLabel: 'Set up',
    );
  }
  if (g != null && !g.scannerEnabled) {
    return const MeshRadioStatus(
      'SOS scanner paused',
      'Phones nearby cannot pass an SOS on through yours.',
      action: MeshRadioAction.resume,
      actionLabel: 'Resume',
    );
  }
  if (i.scanning) {
    return const MeshRadioStatus(
      'Listening for SOS nearby',
      'Your phone passes on any SOS it hears, even without internet.',
      ok: true,
      action: MeshRadioAction.pause,
      actionLabel: 'Pause',
    );
  }
  return const MeshRadioStatus(
    'Not listening',
    'Saarthi is not scanning right now. Check Bluetooth and Nearby devices.',
    action: MeshRadioAction.fix,
    actionLabel: 'Fix',
  );
}
