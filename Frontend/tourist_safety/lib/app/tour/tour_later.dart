import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../prompt_coordinator.dart';
import '../theme/tokens.dart';
import 'chapters.dart';
import 'spots.dart';
import 'tour.dart';

/// Goes on where the tour could not: stops that had nothing to show yet, and small things that are easily missed. Each
/// comes once and by itself, when it is in front of the traveller and nothing else is going on. Whoever does the thing
/// before that is not told about it.
class TourLater with WidgetsBindingObserver {
  TourLater({List<TourStop>? tips, DateTime Function()? now}) : _tips = tips ?? appTips(), _now = now ?? DateTime.now;

  static final instance = TourLater();

  /// Never more than this many on one day, and this far apart.
  static const perDay = 3;
  static const apart = Duration(minutes: 3);

  /// Nobody has touched the screen for this long: they are reading, not on their way somewhere.
  static const _quiet = Duration(milliseconds: 1500);

  static const _kSeen = 'tour_tips_seen', _kDay = 'tour_tips_day', _kOff = 'tour_tips_off';

  final List<TourStop> _tips;
  final DateTime Function() _now;
  final _seen = <String>{};
  bool _off = false;
  String _day = '';
  int _onDay = 0;

  bool Function()? _calm;
  bool _inUse = true;
  late DateTime _notBefore = _now(), _touched = _now();
  Timer? _timer;
  (Object, Rect)? _last;
  PointerDownEvent? _down;
  List<TourStop> _under = const [];

  static String _name(Object spot) => spot is Enum ? spot.name : '$spot';
  Iterable<TourStop> get _owed => _tips.where((t) => !_seen.contains(_name(t.spot)));

  /// From now on tips may come, the first one after [rest]. [calm] says whether nothing else is going on in the app.
  /// [hadTour]: an older version showed its tour, with these stops in it whether or not they had something to show.
  Future<void> start({
    required bool Function() calm,
    Duration rest = const Duration(seconds: 25),
    bool hadTour = false,
  }) async {
    try {
      final kept = await SharedPreferences.getInstance();
      final seen = kept.getStringList(_kSeen);
      _seen.addAll(seen ?? [if (hadTour) for (final s in const [Spots.safety, Spots.tickets, Spots.journey]) s.name]);
      _off = kept.getBool(_kOff) ?? false;
      if ((kept.getString(_kDay) ?? '').split(' ') case [final day, final count]) {
        _day = day;
        _onDay = int.tryParse(count) ?? 0;
      }
    } catch (e) {
      debugPrint('[tour] tips not read: $e');
    }
    if (_calm == null) WidgetsBinding.instance.addObserver(this);
    _calm = calm;
    _notBefore = _now().add(rest);
    TourSpot.onChange = _watch;
    _watch();
  }

  void stop() {
    if (_calm == null) return;
    WidgetsBinding.instance.removeObserver(this);
    _calm = null;
    TourSpot.onChange = null;
    _watch();
  }

  /// The tour has shown it, or they found it themselves.
  void knows(Object spot) {
    if (!_seen.add(_name(spot))) return;
    _watch();
    unawaited(_keep());
  }

  /// Everything again, as for a new traveller.
  Future<void> again() async {
    _seen.clear();
    _off = false;
    _onDay = 0;
    _watch();
    await _keep();
  }

  Future<void> _keep() async {
    try {
      final kept = await SharedPreferences.getInstance();
      await kept.setStringList(_kSeen, _seen.toList());
      await kept.setBool(_kOff, _off);
      await kept.setString(_kDay, '$_day $_onDay');
    } catch (e) {
      debugPrint('[tour] tips not kept: $e');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final inUse = state == AppLifecycleState.resumed;
    if (inUse && !_inUse) {
      final soon = _now().add(const Duration(seconds: 15));
      if (_notBefore.isBefore(soon)) _notBefore = soon;
    }
    _inUse = inUse;
    _watch();
  }

  /// Looks once a second, but only while something that is still to be shown is in the app.
  void _watch() {
    final wait = _calm != null && !_off && _inUse && _owed.any((t) => TourSpot.find(t.spot) != null);
    if (wait == (_timer != null)) return;
    final touches = GestureBinding.instance.pointerRouter;
    if (wait) {
      _timer = Timer.periodic(const Duration(seconds: 1), (_) => _look());
      touches.addGlobalRoute(_onPointer);
    } else {
      _timer?.cancel();
      _timer = null;
      _down = null;
      touches.removeGlobalRoute(_onPointer);
    }
  }

  void _look() {
    final now = _now();
    final before = _last;
    _last = null;
    if (now.isBefore(_notBefore) || now.difference(_touched) < _quiet || _down != null) return;
    if (_day == _dayOf(now) && _onDay >= perDay) return;
    if (Tour.showing.value || PromptCoordinator.instance.isBusy || !(_calm?.call() ?? false)) return;
    for (final tip in _owed) {
      final at = _inFront(tip.spot);
      if (at == null) continue;
      // It has to lie still: the page may be moving, or something may just be opening above it.
      if (before == (tip.spot, at)) {
        _offer(tip);
      } else {
        _last = (tip.spot, at);
      }
      return;
    }
  }

  static String _dayOf(DateTime t) => '${t.year}-${t.month}-${t.day}';

  /// Where [spot] is, when it can be seen well on the page the traveller looks at.
  static Rect? _inFront(Object spot) {
    final box = TourSpot.boxOf(spot);
    final at = box == null ? null : TourSpot.placeOf(box);
    final context = TourSpot.find(spot);
    if (at == null || context == null || !(ModalRoute.of(context)?.isCurrent ?? true)) return null;
    final screen = Offset.zero & MediaQuery.sizeOf(context);
    final pad = MediaQuery.paddingOf(context);
    // What lies in a list goes under the bars; what lies in the bars themselves is always clear.
    final clear = Scrollable.maybeOf(context, axis: Axis.vertical) == null
        ? screen
        : Rect.fromLTRB(
            0,
            pad.top + AppBars.topHeight + AppBars.gap,
            screen.right,
            screen.bottom - pad.bottom - AppBars.bottomHeight - AppBars.gap,
          );
    final seen = at.intersect(clear);
    if (seen.width < at.width * 0.6 || seen.height <= 0) return null;
    return seen.height >= at.height * 0.9 || seen.height >= clear.height * 0.5 ? at : null;
  }

  void _offer(TourStop tip) {
    final id = 'tip:${_name(tip.spot)}';
    PromptCoordinator.instance
      ..forget((shown) => shown == id)
      ..enqueue(PromptTask(
        id: id,
        priority: 60,
        maxWait: const Duration(seconds: 5),
        ready: () => (_calm?.call() ?? false) && _inFront(tip.spot) != null,
        run: () => _show(tip),
      ));
  }

  Future<void> _show(TourStop tip) async {
    final context = TourSpot.find(tip.spot);
    if (context == null || !context.mounted) return;
    DateTime? since;
    final how = await Tour.tip(context, tip, onStop: (_) => since = _now());
    final now = _now();
    _notBefore = now.add(apart);
    // Something else took the screen before it could be read: it comes again another time.
    if (since == null || (how == TourEnd.gaveWay && now.difference(since!) < const Duration(seconds: 3))) return;
    final day = _dayOf(now);
    _onDay = _day == day ? _onDay + 1 : 1;
    _day = day;
    if (how == TourEnd.skipped) _off = true;
    knows(tip.spot);
  }

  void _onPointer(PointerEvent e) {
    if (Tour.showing.value) return;
    if (e is PointerDownEvent) {
      _touched = _now();
      _down = e;
      _under = [
        for (final t in _owed)
          if (t.hand != TourHand.none && (_inFront(t.spot)?.contains(e.position) ?? false)) t,
      ];
    } else if (e is PointerCancelEvent) {
      _down = null;
    } else if (e is PointerUpEvent) {
      _touched = _now();
      final down = _down;
      _down = null;
      if (down == null || _under.isEmpty) return;
      final hand = TourHand.of(e.position - down.position, e.timeStamp - down.timeStamp);
      for (final t in _under) {
        if (t.hand == hand) knows(t.spot);
      }
    }
  }
}
