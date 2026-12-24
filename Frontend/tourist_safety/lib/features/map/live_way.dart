// lib/features/map/live_way.dart
//
// The way somebody is on right now. The phone reads its position every few seconds while the map shows, and only then: behind another
// app or with the screen off it rests, and carries on when the map is back. Turn by turn with a voice is what Google Maps is for.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;

import '../../core/location/location_service.dart';
import '../../core/session/session_manager.dart';
import '../ai/assistant/chat_v2_api.dart';
import 'map_spot.dart';
import 'polyline.dart';
import 'route_follower.dart';
import 'trip_roads.dart';
import 'zones_v2.dart';

/// One of the ways to a place: "Safest", "Fastest".
@immutable
class WayChoice {
  const WayChoice(this.label, this.leg, {this.worst});

  final String label;
  final RoadLeg leg;

  /// The strongest level on it (caution, avoid, danger); null when it is clear.
  final String? worst;

  /// The ways from [here] to [to] as they are now, the safest first. Null when nobody could be asked.
  static Future<List<WayChoice>?> ask(LatLng here, LatLng to, {required String mode}) async {
    try {
      final j = await ChatV2Api.instance.send(
        'POST',
        '/v2/route',
        body: {
          'from': [here.latitude, here.longitude],
          'to': [to.latitude, to.longitude],
          'mode': mode == 'WALK' ? 'walk' : 'drive',
        },
      );
      return [
        for (final w in ((j as Map)['ways'] as List).whereType<Map>())
          if (decodePolyline('${w['poly'] ?? ''}') case final line when line.length > 1)
            WayChoice(
              '${w['label']}',
              RoadLeg(line: line, mode: mode, metres: (w['metres'] as num?)?.round(), seconds: (w['seconds'] as num?)?.round(), read: DateTime.now()),
              worst: w['worst'] as String?,
            ),
      ];
    } catch (e) {
      debugPrint('[way] no choice of ways: $e');
      return null;
    }
  }
}

/// A risk zone further on.
typedef ZoneAhead = ({ZoneV2 zone, double metres});

class LiveWay extends ChangeNotifier {
  LiveWay._() {
    SessionManager.instance.onWipe('the way they are on', end);
  }
  static final LiveWay instance = LiveWay._();

  static const _restAfter = Duration(minutes: 5), _stillAfter = Duration(minutes: 15), _between = Duration(seconds: 20);

  MapSpot? _spot;
  RouteFollower? _follower;
  FollowState? _state;
  StreamSubscription<LocationFix>? _fixes;
  Timer? _watch;
  bool _shown = false, _paused = false, _finding = false;
  DateTime? _lastOn, _lastMove, _asked;
  double _lastAlong = 0;
  int _gen = 0;
  ({RoadLeg way, int zones, int hour, List<({ZoneV2 zone, double from, double to})> list})? _zones;

  /// Where they are going; null while no way is followed.
  MapSpot? get spot => _spot;
  FollowState? get state => _state;
  bool get isOn => _spot != null;
  Track? get track => _follower?.track;

  /// It rests: nobody moved along it for a while, or Location is off.
  bool get paused => _paused;

  /// A new way is being looked for.
  bool get finding => _finding;

  /// Begins to follow [way]. [others] were offered beside it.
  void start(MapSpot spot, RoadLeg way, {List<RoadLeg> others = const []}) {
    _gen++;
    _spot = spot;
    _take(way, others);
    _listen();
    notifyListeners();
  }

  void _take(RoadLeg way, List<RoadLeg> others) {
    _follower = RouteFollower(way, to: _spot!.at, others: others);
    _state = _follower!.state;
    _lastOn = _lastMove = DateTime.now();
    _lastAlong = 0;
    _paused = _finding = false;
  }

  void end() {
    if (_spot == null) return;
    _gen++;
    _rest();
    _spot = _follower = _state = _zones = null;
    _paused = _finding = false;
    notifyListeners();
  }

  void resume() {
    if (_spot == null) return;
    _paused = false;
    _lastOn = _lastMove = DateTime.now();
    _listen();
    notifyListeners();
  }

  /// The map shows, or it does not: only then the position is read.
  set shown(bool on) {
    if (on == _shown) return;
    _shown = on;
    if (_spot == null) return;
    // Back after a while: that nothing was heard meanwhile is no sign of standing still.
    if (on) _lastOn = _lastMove = DateTime.now();
    on ? _listen() : _rest();
  }

  void _listen() {
    _rest();
    if (!_shown || _paused || _spot == null || _state?.at == Follow.there) return;
    final svc = LocationService.instance;
    _fixes = svc.watch(svc.profileFor(LocationNeed.navigation)).listen(_onFix, onError: (Object e) => _pause());
    _watch = Timer.periodic(const Duration(minutes: 1), (_) => _look(DateTime.now()));
  }

  void _rest() {
    unawaited(_fixes?.cancel());
    _watch?.cancel();
    _fixes = _watch = null;
  }

  void _pause() {
    _rest();
    _paused = true;
    notifyListeners();
  }

  void _onFix(LocationFix f) {
    final follower = _follower;
    if (follower == null) return;
    final now = DateTime.now(), s = _state = follower.onFix(f.lat, f.lon, f.accuracyM, f.at);
    if (s.at != Follow.off) _lastOn = now;
    if ((s.along - _lastAlong).abs() > 20 || s.at == Follow.off) {
      _lastAlong = s.along;
      _lastMove = now;
    }
    if (s.at == Follow.there) _rest();
    _look(now);
    notifyListeners();
  }

  /// Strolling about beside the way, or sitting somewhere: the position need not be read all the time.
  void _look(DateTime now) {
    if (_state?.at == Follow.there || _paused) return;
    if (now.difference(_lastOn!) >= _restAfter || now.difference(_lastMove!) >= _stillAfter) _pause();
  }

  /// A new way from where they are now. False when none was found; the old one stays.
  Future<bool> again() async {
    final spot = _spot, here = _state?.here, way = _state?.way, now = DateTime.now();
    if (spot == null || here == null || way == null || _finding) return false;
    if (_asked case final t? when now.difference(t) < _between) return false;
    _asked = now;
    final gen = _gen;
    _finding = true;
    notifyListeners();
    final got = await WayChoice.ask(here, spot.at, mode: way.mode);
    if (gen != _gen) return true; // ended meanwhile
    _finding = false;
    if (got == null || got.isEmpty) {
      notifyListeners();
      return false;
    }
    _take(got.first.leg, [for (final w in got.skip(1)) w.leg]);
    _listen();
    notifyListeners();
    return true;
  }

  /// The next risk zone on the way that holds now, with the metres to it; 0 inside it.
  ZoneAhead? get ahead {
    final f = _follower, s = _state;
    if (f == null || s == null || s.at == Follow.there) return null;
    final now = DateTime.now(), store = ZonesV2Store.instance;
    if (!identical(_zones?.way, f.way) || _zones?.zones != store.revision.value || _zones?.hour != now.hour) {
      _zones = (
        way: f.way,
        zones: store.revision.value,
        hour: now.hour,
        list: [
          for (final z in store.zones)
            if (!z.history && z.levelAt(now) != null && z.crossedBy(f.way.line))
              if (f.track.stretch((p) => z.contains(p.latitude, p.longitude)) case final on?) (zone: z, from: on.from, to: on.to),
        ]..sort((a, b) => a.from.compareTo(b.from)),
      );
    }
    for (final z in _zones!.list) {
      if (z.to > s.along) return (zone: z.zone, metres: (z.from - s.along).clamp(0, double.infinity).toDouble());
    }
    return null;
  }
}
