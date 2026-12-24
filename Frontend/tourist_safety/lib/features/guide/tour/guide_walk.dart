import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart' show AndroidResource, ForegroundNotificationConfig;

import '../../../core/location/geo.dart';
import '../../../core/location/location_service.dart';
import '../../../core/session/session_manager.dart';
import '../../near/near.dart' show metresText;
import 'guide_voice.dart';
import 'tour.dart';
import 'tour_follow.dart';

/// Why no position is read although the stories should follow the traveller.
enum WalkRest { none, still, noLocation }

/// A walk or a tour that is on: tells each story when its stop is reached ([follows]), with the phone in the pocket and without internet,
/// or one after the other. There is one at a time.
class GuideWalk extends ChangeNotifier {
  GuideWalk._() {
    SessionManager.instance.onWipe('the walk they are on', end);
    voice
      ..onEnd = _onEnd
      ..addListener(notifyListeners);
  }
  static final GuideWalk instance = GuideWalk._();

  static const _stillAfter = Duration(minutes: 25), _breath = Duration(milliseconds: 1200);
  static const _intro = 'intro', _ahead = 'ahead', _stop = 'stop:';

  GuideVoice get voice => GuideVoice.instance;

  TourPlan? _plan;
  bool _follows = false, _held = false, _over = false;
  int? _last, _announced;
  TourStep _step = const TourStep();
  double? _farthest;
  LocationFix? _fix, _anchor;
  DateTime _moved = DateTime.now();
  WalkRest _rest = WalkRest.none;
  StreamSubscription<LocationFix>? _fixes;
  Timer? _watch, _then;

  /// Whether a walk goes along with the traveller, whichever page is open.
  final along = ValueNotifier<bool>(false);

  /// Null while nothing is told.
  TourPlan? get plan => _plan;
  bool get isOn => _plan != null;
  bool isOf(String key) => _plan?.key == key;

  /// Whether stories begin where they belong; else they come one after the other.
  bool get follows => _follows;

  /// All stories were heard.
  bool get over => _over;
  WalkRest get rest => _rest;

  /// The stop to walk to and how far it is.
  TourStep get step => _step;

  /// How much of the way to the next stop is done, 0 to 1.
  double get nearer {
    final (m, far) = (_step.metres, _farthest);
    return m == null || far == null || far <= 0 ? 0 : (1 - m / far).clamp(0, 1).toDouble();
  }

  /// The stop whose story is told or paused.
  TalkStop? get telling => switch (voice.id) {
    final id? when id.startsWith(_stop) => _plan?.stop(int.tryParse(id.substring(_stop.length))),
    _ => null,
  };
  bool get welcoming => voice.id == _intro;
  bool get playing => isOn && voice.playing;

  /// The stop heard last.
  int? get last => _last;

  Set<int> get heard => _plan == null ? const {} : Tours.instance.heard(_plan!.key).value;

  /// Begins [plan]; with [follow] the stories wait for the traveller to reach their stop. [at] begins with that stop, [welcome] with the
  /// words before the first one, which otherwise only somebody new to it hears.
  void start(TourPlan plan, {required bool follow, int? at, bool welcome = false}) {
    end();
    _plan = plan;
    _follows = follow && plan.follows;
    _moved = DateTime.now();
    if (plan.stops.every((s) => heard.contains(s.id))) Tours.instance.setHeard(plan.key, const {});
    along.value = _follows;
    if (_follows) {
      _fix = LocationService.instance.lastFix.value;
      if (_fix != null && _fix!.age > const Duration(minutes: 1)) _fix = null;
      _listen();
    }
    if (at != null) {
      tell(at);
    } else if ((welcome || heard.isEmpty) && plan.intro.isNotEmpty) {
      unawaited(voice.play(_intro, plan.intro));
      _prepare();
    } else {
      _go();
    }
    notifyListeners();
  }

  /// Only the welcome, once more or for the first time; the stops follow.
  void welcome(TourPlan plan) {
    if (!isOf(plan.key)) return start(plan, follow: false, welcome: true);
    _then?.cancel();
    _held = _over = false;
    unawaited(voice.play(_intro, plan.intro));
  }

  void end() {
    if (_plan == null) return;
    _silence();
    _then?.cancel();
    unawaited(voice.stop());
    _plan = null;
    along.value = false;
    _follows = _held = _over = false;
    _last = _announced = _farthest = _fix = _anchor = null;
    _step = const TourStep();
    _rest = WalkRest.none;
    notifyListeners();
  }

  /// The story of one stop now, wherever they are.
  void tell(int id) {
    final stop = _plan?.stop(id);
    if (stop == null) return;
    _then?.cancel();
    _held = _over = false;
    _last = id;
    _farthest = null;
    Tours.instance.setHeard(_plan!.key, {...heard, id});
    _measure();
    unawaited(voice.play('$_stop$id', stop.words));
    _prepare();
    notifyListeners();
  }

  void toggle() {
    if (voice.playing) {
      _held = true;
      unawaited(voice.pause());
    } else if (voice.id != null) {
      _held = false;
      unawaited(voice.resume());
    } else if (_plan case final p?) {
      _held = false;
      if (nextStop(p, heard, last: _last) case final s?) tell(s.id);
    }
    notifyListeners();
  }

  /// Quiet, until it is asked to go on.
  void hold() {
    if (voice.playing) toggle();
  }

  /// The next stop now; its story ends the one before.
  void skip() {
    if (_plan case final p?) {
      if (nextStop(p, heard, last: _last) case final s?) tell(s.id);
    }
  }

  void setHeard(Set<int> stops) {
    if (_plan case final p?) {
      Tours.instance.setHeard(p.key, stops);
      _measure();
      notifyListeners();
    }
  }

  /// After a rest: the position is read again.
  void carryOn() {
    _moved = DateTime.now();
    _rest = WalkRest.none;
    if (_follows) _listen();
    notifyListeners();
  }

  void _onEnd(String id) {
    if (_plan == null) return;
    // The next begins after a breath, as a guide walks on.
    _then = Timer(_breath, _go);
  }

  void _go() {
    final p = _plan;
    if (p == null || _held || voice.id != null) return;
    final to = nextStop(p, heard, last: _last);
    if (to == null) {
      _over = true;
      _silence();
      notifyListeners();
      return;
    }
    if (!_follows) return tell(to.id);
    _measure();
    if (_step.start case final s?) return tell(s.id);
    if (_step.metres case final m? when _announced != to.id && _last != null) {
      _announced = to.id;
      final far = metresText(m).replaceAll(' km', ' kilometres').replaceAll(' m', ' metres');
      unawaited(voice.play(_ahead, 'Up next: ${to.title}, about $far to the ${_step.way ?? 'side'}.'));
    }
    notifyListeners();
  }

  /// The sounds of what comes next are made while there is time.
  void _prepare() {
    final p = _plan!;
    final ahead = {...heard};
    int? at = _last;
    for (var i = 0; i < 2; i++) {
      final s = nextStop(p, ahead, last: at);
      if (s == null) return;
      ahead.add(at = s.id);
      _wanted.add(s.words);
    }
    if (!_preparing) unawaited(_makeSounds());
  }

  final _wanted = <String>{};
  bool _preparing = false;

  Future<void> _makeSounds() async {
    _preparing = true;
    while (_wanted.isNotEmpty) {
      final w = _wanted.first;
      _wanted.remove(w);
      if (_plan == null) continue;
      await voice.prepare(w);
    }
    _preparing = false;
  }

  void _measure() {
    final (p, f) = (_plan, _fix);
    if (p == null || !_follows) return;
    if (f == null) {
      final to = nextStop(p, heard, last: _last);
      _step = TourStep(start: to != null && !to.placed ? to : null, next: to);
      return;
    }
    final before = _step.next?.id;
    _step = next(p, f, heard, last: _last);
    final m = _step.metres;
    if (m != null && (_farthest == null || m > _farthest! || before != _step.next?.id)) _farthest = m;
  }

  void _listen() {
    unawaited(_fixes?.cancel());
    final svc = LocationService.instance;
    _fixes = svc
        .watch(
          svc.profileFor(LocationNeed.navigation),
          // With it the phone goes on reading its position in the pocket.
          notification: ForegroundNotificationConfig(
            notificationTitle: _plan!.title,
            notificationText: 'Stories begin when you reach a stop.',
            notificationChannelName: 'Guided walks',
            notificationIcon: const AndroidResource(name: 'ic_stat_saarthi', defType: 'drawable'),
            enableWakeLock: true,
            setOngoing: true,
          ),
        )
        .listen(
          _onFix,
          onError: (Object e) {
            debugPrint('[guide] no position: $e');
            _silence();
            _rest = WalkRest.noLocation;
            notifyListeners();
          },
        );
    _watch?.cancel();
    _watch = Timer.periodic(const Duration(minutes: 1), (_) => _look());
  }

  /// No position is read any more.
  void _silence() {
    unawaited(_fixes?.cancel());
    _watch?.cancel();
    _fixes = _watch = null;
  }

  void _look() {
    if (voice.playing) {
      _moved = DateTime.now();
    } else if (DateTime.now().difference(_moved) > _stillAfter) {
      _silence();
      _rest = WalkRest.still;
      notifyListeners();
    }
  }

  void _onFix(LocationFix f) => onFix(f);

  @visibleForTesting
  void onFix(LocationFix f) {
    if (_plan == null || !_follows) return;
    _fix = f;
    _rest = WalkRest.none;
    final a = _anchor;
    if (a == null || distanceM(a.lat, a.lon, f.lat, f.lon) > 40 + f.accuracyM / 2) {
      _anchor = f;
      _moved = DateTime.now();
    }
    _measure();
    if (!_held && !_over && voice.id == null && !(_then?.isActive ?? false)) {
      if (_step.start case final s?) {
        unawaited(HapticFeedback.mediumImpact());
        tell(s.id);
        return;
      }
    }
    notifyListeners();
  }
}
