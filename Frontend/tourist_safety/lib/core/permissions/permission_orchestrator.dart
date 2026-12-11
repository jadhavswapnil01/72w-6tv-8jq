import '../push/fcm_token_sync.dart' show StringStore;

/// Something the user turns on that needs permissions.
enum Feature { guardian, mesh, notifications }

/// One thing Android must allow. Runtime permissions, system switches and OEM screens alike.
enum Need {
  notifications,
  location,
  locationServices,
  activity,
  nearby,
  backgroundLocation,
  batteryOptimization,
  autostart,
}

/// [unchecked]/[checked] are for screens Android cannot report on (OEM autostart).
enum NeedState { granted, denied, blocked, unchecked, checked }

class DeviceProfile {
  const DeviceProfile({required this.sdkInt, required this.manufacturer});

  final int sdkInt;
  final String manufacturer;
}

const _autostartMakers = {
  'xiaomi', 'redmi', 'poco', 'oppo', 'realme', 'vivo', 'oneplus', 'huawei', 'honor', 'samsung', //
};

/// Makers whose phones stop apps after a restart unless an "autostart" switch allows them.
bool hasAutostartScreen(String manufacturer) => _autostartMakers.contains(manufacturer.trim().toLowerCase());

/// What [feature] needs on [device], in the order to ask. Version-aware: notifications are a
/// permission from Android 13, nearby devices from 12 (location before), physical activity and
/// background location from 10.
List<Need> needsFor(Feature feature, DeviceProfile device) => switch (feature) {
      Feature.guardian => [
          if (device.sdkInt >= 33) Need.notifications,
          Need.location,
          Need.locationServices,
          if (device.sdkInt >= 29) Need.activity,
          if (device.sdkInt >= 29) Need.backgroundLocation,
          Need.batteryOptimization,
          if (hasAutostartScreen(device.manufacturer)) Need.autostart,
        ],
      Feature.mesh => [
          if (device.sdkInt >= 33) Need.notifications,
          device.sdkInt >= 31 ? Need.nearby : Need.location,
        ],
      Feature.notifications => [if (device.sdkInt >= 33) Need.notifications],
    };

/// Without these the feature does not work at all; everything else makes it work better.
Set<Need> requiredFor(Feature feature, DeviceProfile device) => switch (feature) {
      Feature.guardian => {Need.location},
      Feature.mesh => {device.sdkInt >= 31 ? Need.nearby : Need.location},
      Feature.notifications => {if (device.sdkInt >= 33) Need.notifications},
    };

/// Needs answered by an in-app system dialog; the others open a system screen.
/// (Background location is a dialog too, but must be asked alone, after location.)
const dialogNeeds = {Need.notifications, Need.location, Need.activity, Need.nearby};

class PermissionReport {
  PermissionReport(this.states, this.required);

  /// Every need, in asking order.
  final Map<Need, NeedState> states;
  final Set<Need> required;

  bool get ready => required.every((n) => states[n] == NeedState.granted);

  List<Need> get missing => [
        for (final e in states.entries)
          if (e.value != NeedState.granted && e.value != NeedState.checked) e.key,
      ];
}

/// The device side: reads and asks permissions, opens system screens.
abstract interface class PermissionPlatform {
  Future<DeviceProfile> device();

  /// Current state of [need] ([Need.autostart] is never asked here).
  Future<NeedState> state(Need need);

  /// Shows the system dialog(s) for [needs].
  Future<void> request(List<Need> needs);

  /// Opens the system screen where [need] is turned on (app details when it was blocked).
  Future<bool> openSettings(Need need);

  /// Shows the system's in-app "turn on device location" dialog. Returns whether location is on afterwards.
  /// Needs the location permission first.
  Future<bool> promptDeviceLocation();
}

/// Asks for what a feature needs, when it needs it: dialogs together, never again once
/// blocked (settings instead), background location alone and only after location,
/// system screens only when the user taps them.
class PermissionOrchestrator {
  PermissionOrchestrator({required this.platform, required this.store});

  final PermissionPlatform platform;
  final StringStore store;

  static const _autostartKey = 'permissions_autostart_checked';

  /// The user refused the in-app dialog this session: the next tap on the row opens Settings instead.
  bool _serviceDeclined = false;

  Future<void> _promptService() async {
    final on = await platform.promptDeviceLocation();
    _serviceDeclined = !on;
  }

  Future<PermissionReport> report(Feature feature) => reportAll([feature]);

  /// One report for several features (each need once).
  Future<PermissionReport> reportAll(List<Feature> features) async {
    final device = await platform.device();
    final needs = <Need>{for (final f in features) ...needsFor(f, device)};
    final states = <Need, NeedState>{};
    for (final need in needs) {
      states[need] = await _state(need);
    }
    return PermissionReport(states, {for (final f in features) ...requiredFor(f, device)});
  }

  /// Asks, in one go, every dialog permission [feature] needs that is not yet decided.
  Future<PermissionReport> ensure(Feature feature) => ensureAll([feature]);

  Future<PermissionReport> ensureAll(List<Feature> features) async {
    final before = await reportAll(features);
    final ask = [
      for (final e in before.states.entries)
        if (dialogNeeds.contains(e.key) && e.value == NeedState.denied) e.key,
    ];
    if (ask.isNotEmpty) await platform.request(ask);
    var after = ask.isEmpty ? before : await reportAll(features);
    // Device-location switch: in-app dialog, only once location itself is allowed.
    if (after.states[Need.locationServices] == NeedState.denied &&
        after.states[Need.location] == NeedState.granted &&
        !_serviceDeclined) {
      await _promptService();
      after = await reportAll(features);
    }
    return after;
  }

  /// What tapping [need]'s row does.
  Future<PermissionReport> fix(Feature feature, Need need) => fixAll([feature], need);

  Future<PermissionReport> fixAll(List<Feature> features, Need need) async {
    if (need == Need.autostart) {
      await platform.openSettings(need);
      await store.write(_autostartKey, '1');
      return reportAll(features);
    }
    if (need == Need.locationServices) {
      if (await platform.state(need) == NeedState.granted) return reportAll(features);
      // The in-app dialog needs the location permission: ask for that first.
      if (await platform.state(Need.location) != NeedState.granted) return fixAll(features, Need.location);
      if (_serviceDeclined) {
        _serviceDeclined = false; // the user insisted: Android's own screen
        await platform.openSettings(need);
      } else {
        await _promptService();
      }
      return reportAll(features);
    }
    final state = await platform.state(need);
    if (state == NeedState.granted) return reportAll(features);
    if (need == Need.backgroundLocation && await platform.state(Need.location) != NeedState.granted) {
      return reportAll(features);
    }
    final dialog = dialogNeeds.contains(need) || need == Need.backgroundLocation;
    if (state == NeedState.blocked || !dialog) {
      await platform.openSettings(need);
    } else {
      await platform.request([need]);
    }
    return reportAll(features);
  }

  Future<NeedState> _state(Need need) async {
    if (need == Need.autostart) {
      return await store.read(_autostartKey) == null ? NeedState.unchecked : NeedState.checked;
    }
    return platform.state(need);
  }
}
