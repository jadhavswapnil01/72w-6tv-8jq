// lib/core/location/location_service.dart
//
// ONE place that decides how the Dart side asks for location.
//   * ambient()  -> cache -> last known -> one low-power fix (cell/Wi-Fi level). Never starts GPS.
//   * precise()  -> one high-accuracy fix, only for things that need it (own SOS, "where am I" tap).
//   * watch()    -> a position stream with a profile (live share, navigation).
//   * grant()    -> detects "approximate only" on Android 12+ (permission_handler cannot).
//   * saver      -> battery-saver mode (Auto follows battery <= 20% / OS battery saver).
//
// Needs geolocator (recent 14.x, which reports precise/reduced on Android), battery_plus,
// shared_preferences. `LocationAccuracyStatus.unknown` is treated as precise.
import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum LocationNeed { ambient, navigation, liveShare, sos }

enum LocationGrant { serviceOff, denied, deniedForever, approximate, precise }

enum PowerPreference { auto, normal, saver }

enum FixOrigin { fresh, lastKnown, cached }

@immutable
class LocationFix {
  const LocationFix({
    required this.lat,
    required this.lon,
    required this.accuracyM,
    required this.at,
    this.origin = FixOrigin.fresh,
  });

  final double lat;
  final double lon;
  final double accuracyM;
  final DateTime at;
  final FixOrigin origin;

  Duration get age => DateTime.now().difference(at);

  /// Worse than ~150 m: this is a cell/Wi-Fi estimate, not GPS.
  bool get isApproximate => accuracyM > LocationService.approximateAboveM;

  String get accuracyLabel =>
      accuracyM >= 1000 ? '±${(accuracyM / 1000).toStringAsFixed(1)} km' : '±${accuracyM.round()} m';

  LocationFix withOrigin(FixOrigin o) => LocationFix(lat: lat, lon: lon, accuracyM: accuracyM, at: at, origin: o);

  Map<String, Object> toJson() => {'lat': lat, 'lon': lon, 'acc': accuracyM, 'at': at.millisecondsSinceEpoch};

  static LocationFix? fromJson(Object? j) {
    if (j is! Map) return null;
    final lat = (j['lat'] as num?)?.toDouble();
    final lon = (j['lon'] as num?)?.toDouble();
    final acc = (j['acc'] as num?)?.toDouble();
    final at = (j['at'] as num?)?.toInt();
    if (lat == null || lon == null || acc == null || at == null) return null;
    return LocationFix(
      lat: lat,
      lon: lon,
      accuracyM: acc,
      at: DateTime.fromMillisecondsSinceEpoch(at),
      origin: FixOrigin.cached,
    );
  }
}

@immutable
class LocationProfile {
  const LocationProfile({required this.accuracy, required this.distanceFilterM, required this.interval});
  final LocationAccuracy accuracy;
  final int distanceFilterM;
  final Duration interval;
}

class LocationService {
  LocationService._();
  static final LocationService instance = LocationService._();

  static const double approximateAboveM = 150;
  static const _fixKey = 'loc_last_fix_v1';
  static const _powerKey = 'loc_power_pref_v1';

  /// Last fix from any source (also persisted, so a cold start has somewhere to centre).
  final lastFix = ValueNotifier<LocationFix?>(null);

  /// Last permission state seen by [grant]; null until asked.
  final grantState = ValueNotifier<LocationGrant?>(null);

  final preference = ValueNotifier<PowerPreference>(PowerPreference.auto);

  /// The effective battery-saver state (preference + battery).
  final saverMode = ValueNotifier<bool>(false);

  final _battery = Battery();
  StreamSubscription<BatteryState>? _batterySub;
  int _batteryPct = 100;
  bool _charging = false;
  bool _osSaver = false;
  Future<void>? _init;
  DateTime? _persistedAt;
  Future<LocationFix?>? _ambientInflight;

  Future<void> init() => _init ??= _doInit();

  Future<void> _doInit() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_fixKey);
      if (raw != null) lastFix.value = LocationFix.fromJson(jsonDecode(raw));
      final pref = prefs.getString(_powerKey);
      preference.value = PowerPreference.values.firstWhere((e) => e.name == pref, orElse: () => PowerPreference.auto);
    } catch (e) {
      debugPrint('[loc] init: $e');
    }
    await refreshPower();
    try {
      await _batterySub?.cancel();
      _batterySub = _battery.onBatteryStateChanged.listen((_) => unawaited(refreshPower()));
    } catch (_) {}
  }

  // ---------------------------------------------------------------- power

  Future<void> setPreference(PowerPreference p) async {
    preference.value = p;
    _recomputeSaver();
    try {
      (await SharedPreferences.getInstance()).setString(_powerKey, p.name);
    } catch (_) {}
  }

  Future<void> refreshPower() async {
    try {
      _batteryPct = await _battery.batteryLevel;
      final st = await _battery.batteryState;
      _charging = st == BatteryState.charging || st == BatteryState.full;
      _osSaver = await _battery.isInBatterySaveMode;
    } catch (_) {}
    _recomputeSaver();
  }

  void _recomputeSaver() {
    saverMode.value = switch (preference.value) {
      PowerPreference.saver => true,
      PowerPreference.normal => false,
      PowerPreference.auto => !_charging && (_osSaver || _batteryPct <= 20),
    };
  }

  /// What each feature may spend. SOS is never degraded by saver mode.
  LocationProfile profileFor(LocationNeed need) {
    final s = saverMode.value;
    return switch (need) {
      LocationNeed.sos => const LocationProfile(
          accuracy: LocationAccuracy.best, distanceFilterM: 0, interval: Duration(seconds: 5)),
      LocationNeed.navigation => const LocationProfile(
          accuracy: LocationAccuracy.high, distanceFilterM: 5, interval: Duration(seconds: 3)),
      LocationNeed.liveShare => s
          ? const LocationProfile(
              accuracy: LocationAccuracy.medium, distanceFilterM: 50, interval: Duration(seconds: 60))
          : const LocationProfile(
              accuracy: LocationAccuracy.high, distanceFilterM: 15, interval: Duration(seconds: 15)),
      LocationNeed.ambient => s
          ? const LocationProfile(
              accuracy: LocationAccuracy.low, distanceFilterM: 500, interval: Duration(minutes: 5))
          : const LocationProfile(
              accuracy: LocationAccuracy.medium, distanceFilterM: 100, interval: Duration(seconds: 60)),
    };
  }

  // ------------------------------------------------------------ permission

  /// Service + permission + precise/approximate, in one answer. [request] shows the system
  /// prompt when permission was never decided.
  Future<LocationGrant> grant({bool request = false}) async {
    LocationGrant result;
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        result = LocationGrant.serviceOff;
      } else {
        var p = await Geolocator.checkPermission();
        if (p == LocationPermission.denied && request) p = await Geolocator.requestPermission();
        if (p == LocationPermission.denied) {
          result = LocationGrant.denied;
        } else if (p == LocationPermission.deniedForever) {
          result = LocationGrant.deniedForever;
        } else {
          var acc = LocationAccuracyStatus.precise;
          try {
            acc = await Geolocator.getLocationAccuracy();
          } catch (_) {}
          result = acc == LocationAccuracyStatus.reduced ? LocationGrant.approximate : LocationGrant.precise;
        }
      }
    } catch (e) {
      debugPrint('[loc] grant: $e');
      result = LocationGrant.denied;
    }
    grantState.value = result;
    return result;
  }

  // ----------------------------------------------------------------- fixes

  /// Cheap "roughly where is the user": cache, then the phone's last known position, then ONE
  /// balanced/low-power fix (cell/Wi-Fi, no GPS). Falls back to an older fix rather than nothing.
  Future<LocationFix?> ambient({Duration? maxAge, bool prompt = false}) async {
    await init();
    final limit = maxAge ?? (saverMode.value ? const Duration(minutes: 15) : const Duration(minutes: 3));
    final cached = lastFix.value;
    if (cached != null && cached.age <= limit) return cached;
    return _ambientInflight ??= _ambientFresh(limit, prompt).whenComplete(() => _ambientInflight = null);
  }

  Future<LocationFix?> _ambientFresh(Duration limit, bool prompt) async {
    final g = await grant(request: prompt);
    if (g != LocationGrant.approximate && g != LocationGrant.precise) return lastFix.value;
    final lk = await lastKnown();
    if (lk != null && lk.age <= limit) return _accept(lk);
    try {
      final p = profileFor(LocationNeed.ambient);
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: LocationSettings(accuracy: p.accuracy, timeLimit: const Duration(seconds: 12)),
      );
      return _accept(_fromPosition(pos, FixOrigin.fresh));
    } catch (e) {
      debugPrint('[loc] ambient fix failed: $e');
      return lastFix.value ?? lk;
    }
  }

  /// The phone's last known position (no radio wake-up).
  Future<LocationFix?> lastKnown() async {
    try {
      final pos = await Geolocator.getLastKnownPosition();
      return pos == null ? null : _fromPosition(pos, FixOrigin.lastKnown);
    } catch (_) {
      return null;
    }
  }

  /// One high-accuracy fix. Only for what truly needs it: own SOS, the "where am I" button.
  Future<LocationFix?> precise({Duration timeout = const Duration(seconds: 20)}) async {
    final g = await grant(request: true);
    if (g != LocationGrant.approximate && g != LocationGrant.precise) return null;
    try {
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: LocationSettings(accuracy: LocationAccuracy.high, timeLimit: timeout),
      );
      return _accept(_fromPosition(pos, FixOrigin.fresh));
    } catch (e) {
      debugPrint('[loc] precise fix failed: $e');
      return null;
    }
  }

  /// A position stream. With [notification] on Android the plugin runs a foreground service, so
  /// updates continue with the screen off (the user sees the notification).
  Stream<LocationFix> watch(LocationProfile p, {ForegroundNotificationConfig? notification}) {
    final LocationSettings settings = Platform.isAndroid
        ? AndroidSettings(
            accuracy: p.accuracy,
            distanceFilter: p.distanceFilterM,
            intervalDuration: p.interval,
            foregroundNotificationConfig: notification,
          )
        : LocationSettings(accuracy: p.accuracy, distanceFilter: p.distanceFilterM);
    return Geolocator.getPositionStream(locationSettings: settings)
        .map((pos) => _accept(_fromPosition(pos, FixOrigin.fresh)));
  }

  // --------------------------------------------------------------- helpers

  LocationFix _fromPosition(Position pos, FixOrigin origin) => LocationFix(
        lat: pos.latitude,
        lon: pos.longitude,
        accuracyM: pos.accuracy <= 0 ? 5000 : pos.accuracy,
        at: pos.timestamp,
        origin: origin,
      );

  LocationFix _accept(LocationFix fix) {
    final old = lastFix.value;
    if (old == null || !fix.at.isBefore(old.at)) lastFix.value = fix;
    final now = DateTime.now();
    if (_persistedAt == null || now.difference(_persistedAt!) > const Duration(seconds: 30)) {
      _persistedAt = now;
      unawaited(SharedPreferences.getInstance().then((p) => p.setString(_fixKey, jsonEncode(fix.toJson()))));
    }
    return fix;
  }
}
