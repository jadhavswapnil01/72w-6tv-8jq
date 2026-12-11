import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:saarthi_core/saarthi_core.dart';

/// The phone's Location switch, seen at once and turned on from inside the app (Task 13).
///
/// [on] follows the system switch (the moment it flips); [turnOn] shows the system's one-tap dialog
/// over the app and never sends the user to the Settings screen, except when that dialog cannot show.
class LocationSwitch {
  LocationSwitch._() {
    _sub = Geolocator.getServiceStatusStream().listen(
      (s) => _set(s == ServiceStatus.enabled),
      onError: (Object e) => debugPrint('[location] switch stream: $e'),
    );
    unawaited(_refresh());
  }

  static final LocationSwitch instance = LocationSwitch._();

  // ignore: unused_field
  late final StreamSubscription<ServiceStatus> _sub;
  final _changes = StreamController<bool>.broadcast();
  bool _current = true;

  /// Every change of the switch.
  Stream<bool> get on => _changes.stream;

  /// Last known state (true until first read).
  bool get current => _current;

  void _set(bool v) {
    if (v == _current) return;
    _current = v;
    _changes.add(v);
  }

  Future<void> _refresh() async {
    try {
      _set(await SaarthiCore.isLocationOn());
    } catch (e) {
      debugPrint('[location] read: $e');
    }
  }

  /// Shows the system's "Turn on location" dialog. True when Location is on afterwards.
  Future<bool> turnOn() async {
    try {
      final on = await SaarthiCore.requestLocationOn();
      _set(on);
      return on;
    } catch (e) {
      // No Play services dialog on this phone: the Settings screen is the only way left.
      debugPrint('[location] in-app dialog unavailable: $e');
      await SaarthiCore.openSystemSettings(SystemSetting.location);
      await _refresh();
      return _current;
    }
  }
}
