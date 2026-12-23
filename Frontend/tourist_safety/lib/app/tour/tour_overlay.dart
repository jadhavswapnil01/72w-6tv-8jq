import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../shell/saarthi_bottom_bar.dart';
import '../theme/tokens.dart';
import 'tour.dart';
import 'tour_card.dart';
import 'tour_hand.dart';

/// The shade over the app with its light, the card and the finger. Lives in the root overlay while a tour runs.
class TourOverlay extends StatefulWidget {
  const TourOverlay({
    super.key,
    required this.chapters,
    required this.openTab,
    required this.onEnd,
    required this.onTop,
    required this.onBack,
    required this.light,
    this.onStop,
    this.tip = false,
  });

  final List<TourChapter> chapters;

  /// One stop by itself, away from the tour.
  final bool tip;
  final ValueChanged<int> openTab;
  final ValueChanged<TourStop>? onStop;
  final ValueChanged<TourEnd> onEnd;

  /// False as soon as another page or dialog covers the one the tour belongs to.
  final bool Function() onTop;

  /// Hands out what the phone's back button does.
  final ValueChanged<bool Function()> onBack;

  /// Told where the light is.
  final ValueNotifier<RRect?> light;

  @override
  State<TourOverlay> createState() => _TourOverlayState();
}

class _TourOverlayState extends State<TourOverlay> with TickerProviderStateMixin {
  /// Air between an item and the edge of its light.
  static const _air = 6.0;

  /// Where an item that had to be scrolled into view comes to rest (0 top, 1 bottom).
  static const _restAt = 0.28;

  late final _stops = [
    for (final c in widget.chapters) ...[
      if (c.empty case final s?) (c, s),
      for (final s in c.stops) (c, s),
    ],
  ];

  late final Ticker _ticker = createTicker(_onFrame);

  /// The shade as a whole, the light opening and closing, and the light on its way to the next item.
  late final _shade = AnimationController(vsync: this, duration: AppMotion.long);
  late final _open = AnimationController(vsync: this, duration: AppMotion.long, reverseDuration: AppMotion.short);
  late final _move = AnimationController(vsync: this, duration: AppMotion.long, value: 1);

  /// The card on its way to the foot of the screen, out of the way of an item that is open.
  late final _foot = AnimationController(vsync: this, duration: AppMotion.long);

  /// The time of the stop on screen: when it is up, the tour goes on by itself.
  late final _time = AnimationController(vsync: this)
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed && !_between && !_tried) _next();
    });

  /// The stop on screen; -1 before the first.
  int _at = -1;

  /// Grows with every step: a wait that belongs to an older one gives up.
  int _turn = 0;
  Duration _now = Duration.zero;
  bool _between = true;
  bool _tried = false;
  bool _told = false;
  TourChapter? _coming;

  /// The traveller touched the item: they know where it is, the finger steps aside.
  bool _used = false;

  /// What the item does by itself, the move of the finger in it, and the other item the light went to for it.
  TourStage? _stage;
  (TourHand, int)? _finger;
  Object? _elsewhere;

  /// Whether the item in the light is open, for one that opens in place, and whether the card has made room for it.
  ValueNotifier<bool>? _opens;
  bool _folded = false;

  /// The item's own shape: what is drawn as large as the item, and its corners; and the list it lies in.
  RenderBox? _shape;
  double _corner = 0;
  ScrollableState? _list;
  RRect? _from;
  PointerDownEvent? _down;

  /// Since when the item cannot be seen as it should.
  Duration? _astray;

  bool get _still => MediaQuery.disableAnimationsOf(context);

  @override
  void initState() {
    super.initState();
    _coming = _stops.isEmpty || widget.tip ? null : _stops.first.$1;
    widget.onBack(_back);
    _ticker.start();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_still) {
        for (final c in [_shade, _open, _move, _foot]) {
          c
            ..duration = Duration.zero
            ..reverseDuration = Duration.zero;
        }
      }
      unawaited(_shade.forward());
      unawaited(_go(0));
    });
  }

  @override
  void dispose() {
    _turn++;
    _stage?.leave();
    _opens?.removeListener(_onOpens);
    // Taken down together with the app around it (a sign-out): nobody may think it is still showing.
    final end = widget.onEnd;
    scheduleMicrotask(() => end(TourEnd.gaveWay));
    _time.dispose();
    _ticker.dispose();
    _shade.dispose();
    _open.dispose();
    _move.dispose();
    _foot.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------------------------------------ where things are

  static bool _isThere(TourStop stop) {
    final item = TourSpot.boxOf(stop.spot);
    return item != null && TourSpot.placeOf(item) != null;
  }

  Rect get _screen => Offset.zero & MediaQuery.sizeOf(context);

  /// Where what lies in a list can be seen: between the app's bars, which float over it.
  Rect get _free {
    final pad = MediaQuery.paddingOf(context);
    return Rect.fromLTRB(
      4,
      pad.top + AppBars.gap + AppBars.topHeight,
      _screen.right - 4,
      _screen.bottom - pad.bottom - AppBars.gap - AppBars.bottomHeight - SaarthiBottomBar.sosOverhang,
    );
  }

  static ScrollableState? _listOf(Object spot) {
    final item = TourSpot.find(spot);
    return item == null || !item.mounted ? null : Scrollable.maybeOf(item, axis: Axis.vertical);
  }

  bool _onScreen(Rect r) {
    final seen = r.intersect(_screen);
    if (seen.width <= 0 || seen.height <= 0) return false;
    if (widget.tip) return true; // whoever offers it has looked
    return seen.width * seen.height >= 0.5 * math.min(r.width * r.height, _screen.width * _screen.height);
  }

  /// Clear of the bars at the top and the bottom.
  bool _clear(Rect r) {
    final free = _free;
    return r.top >= free.top && (r.bottom <= free.bottom || r.height > free.height);
  }

  static Future<void> _scrollTo(Object spot, ScrollableState list, {required bool still}) async {
    final item = TourSpot.boxOf(spot);
    if (item == null || !item.attached) return;
    await list.position.ensureVisible(
      item,
      alignment: _restAt,
      duration: still ? Duration.zero : AppMotion.long,
      curve: AppMotion.standard,
    );
  }

  /// Looks for what gives the item its shape: the first thing inside it, nearly as large, that has corners.
  void _learnShape(Object spot, RenderBox item) {
    _shape = item;
    _list = _listOf(spot);
    final size = item.size;
    final round = size.shortestSide <= 72 && size.longestSide / size.shortestSide < 1.25;
    _corner = round ? size.shortestSide / 2 : (size.longestSide > 480 ? AppRadii.xl : AppRadii.md + 2);
    var found = false;
    void look(RenderObject o, int depth) {
      if (found || depth > 24) return;
      if (o is RenderBox && o.hasSize) {
        if (o.size.width < size.width * 0.8 || o.size.height < size.height * 0.8) return;
        final corner = _cornerOf(o);
        if (corner != null) {
          found = true;
          _shape = o;
          _corner = math.min(corner, o.size.shortestSide / 2);
          return;
        }
      }
      o.visitChildren((c) => look(c, depth + 1));
    }

    look(item, 0);
  }

  static double? _cornerOf(RenderBox o) {
    double? of(BorderRadiusGeometry? r) {
      final x = r?.resolve(TextDirection.ltr).topLeft.x ?? 0;
      return x > 0 ? x : null;
    }

    double? shaped(ShapeBorder s) => switch (s) {
      CircleBorder() || StadiumBorder() => double.infinity,
      RoundedRectangleBorder(:final borderRadius) => of(borderRadius),
      ContinuousRectangleBorder(:final borderRadius) => of(borderRadius),
      _ => null,
    };
    return switch (o) {
      RenderDecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle)) => double.infinity,
      RenderDecoratedBox(decoration: BoxDecoration(:final borderRadius)) => of(borderRadius),
      RenderDecoratedBox(decoration: ShapeDecoration(:final shape)) => shaped(shape),
      RenderPhysicalShape(clipper: ShapeBorderClipper(:final shape)) => shaped(shape),
      RenderPhysicalModel(shape: BoxShape.circle) => double.infinity,
      RenderPhysicalModel(:final borderRadius) => of(borderRadius),
      RenderClipRRect(:final borderRadius) => of(borderRadius),
      _ => null,
    };
  }

  /// The light around the item as it is right now.
  RRect? _around() {
    if (_at < 0) return null;
    if (!(_shape?.attached ?? false)) {
      final spot = _elsewhere ?? _stops[_at].$2.spot;
      final item = TourSpot.boxOf(spot); // built anew
      if (item == null || !item.attached || !item.hasSize) return null;
      _learnShape(spot, item);
    }
    final r = TourSpot.placeOf(_shape!);
    if (r == null) return null;
    final lit = r.inflate(_air).intersect(_list == null ? _screen.deflate(4) : _free);
    return lit.width <= 0 || lit.height <= 0 ? null : RRect.fromRectAndRadius(lit, Radius.circular(math.min(_corner + _air, lit.shortestSide / 2)));
  }

  /// Every frame: the light goes where its item is.
  void _onFrame(Duration now) {
    _now = now;
    if (!widget.onTop()) {
      widget.onEnd(_tried ? TourEnd.done : TourEnd.gaveWay); // what they tried may have opened a page
      return;
    }
    _keepInSight();
    final to = _around();
    if (to == null) return;
    final t = AppMotion.standard.transform(_move.value);
    widget.light.value = _from == null || t >= 1 ? to : RRect.lerp(_from, to, t);
  }

  /// The item was scrolled away, or something came in above it: once the page rests, it is brought back. One that is
  /// gone altogether ends its stop, and so does a tip whose item they scrolled away.
  void _keepInSight() {
    if (_at < 0 || _between || _tried || _elsewhere != null || _down != null) {
      _astray = null;
      return;
    }
    final spot = _stops[_at].$2.spot;
    final item = TourSpot.boxOf(spot);
    final r = item == null ? null : TourSpot.placeOf(item);
    final list = _list;
    if (r != null) {
      final seen = math.min(r.bottom, _free.bottom) - math.max(r.top, _free.top);
      final fine = list == null || (widget.tip || _folded ? seen >= math.min(120, r.height / 2) : _clear(r));
      if (fine || !list.mounted || list.position.isScrollingNotifier.value) {
        _astray = null;
        return;
      }
    }
    final since = _now - (_astray ??= _now);
    if (r != null && list != null && !widget.tip) {
      if (since < const Duration(milliseconds: 300)) return;
      _astray = null;
      unawaited(_scrollTo(spot, list, still: _still));
    } else if (since > const Duration(milliseconds: 1200)) {
      _astray = null;
      widget.tip ? widget.onEnd(TourEnd.done) : unawaited(_go(_at + 1));
    }
  }

  // ------------------------------------------------------------------------------------------ going on

  /// Whether [chapter] says "nothing here yet": waits until it shows that, or one of its items.
  Future<bool> _hasNothing(TourChapter chapter, {required Duration patience, required bool Function() gone}) async {
    final empty = chapter.empty;
    if (empty == null) return false;
    for (final since = _now; _now - since < patience;) {
      if (_isThere(empty)) return true;
      if (chapter.stops.any(_isThere)) return false;
      await SchedulerBinding.instance.endOfFrame;
      if (gone()) return false;
    }
    return false;
  }

  /// Waits until the item of [stop] is on screen and at rest. One that never rests counts as there: the light follows
  /// it. One that is still missing a while after [others] of its tab are there is not coming.
  Future<bool> _arrives(
    TourStop stop, {
    required Duration patience,
    required bool Function() gone,
    required bool Function() others,
  }) async {
    final spot = stop.spot;
    final since = _now;
    Rect? last;
    Duration? alone;
    var still = 0, scrolls = 0;
    while (_now - since < patience) {
      await SchedulerBinding.instance.endOfFrame;
      if (gone()) return false;
      final item = TourSpot.boxOf(spot);
      final r = item == null ? null : TourSpot.placeOf(item);
      if (r == null) {
        still = 0;
        last = null;
        if (!others()) {
          alone = null;
        } else if (_now - (alone ??= _now) > stop.grace) {
          return false;
        }
        continue;
      }
      still = last != null && (r.topLeft - last.topLeft).distance < 0.5 && r.size == last.size ? still + 1 : 0;
      last = r;
      // Scrolled when the page lies still: something above the item may just be opening or closing.
      final rests = still >= 3 || _now - since > const Duration(milliseconds: 600);
      final list = !widget.tip && rests && scrolls < 3 && !_clear(r) ? _listOf(spot) : null;
      if (list != null) {
        scrolls++;
        await _scrollTo(spot, list, still: _still);
        if (gone()) return false;
        still = 0;
        last = null;
        continue;
      }
      if (still >= 3 && _onScreen(r)) return true;
    }
    return last != null && _onScreen(last);
  }

  /// Shows stop [to], or the next one after it (before it, with [step] -1) whose item is there.
  Future<void> _go(int to, {int step = 1}) async {
    final turn = ++_turn;
    bool gone() => !mounted || turn != _turn;
    _stage?.leave();
    _stage = null;
    _time.stop();
    _letGo();
    var tab = _at >= 0 ? _stops[_at].$1 : null;
    var opened = _now;
    for (var i = to; i >= 0 && i < _stops.length; i += step) {
      final (chapter, stop) = _stops[i];
      final sameTab = _at >= 0 && _stops[_at].$1 == chapter;
      final sameView = sameTab && stop.before == null && _stops[_at].$2.before == null;
      if (!_between || !sameTab) {
        setState(() {
          _between = true;
          if (!sameTab && !widget.tip) _coming = chapter;
        });
      }
      if (!sameView) {
        await _open.reverse();
        if (gone()) return;
      }
      widget.openTab(chapter.tab);
      stop.before?.call();
      if (tab != chapter) opened = _now;
      tab = chapter;
      // A tab that comes up for the first time may take a while: all its stops share that time.
      Duration patience() => Duration(milliseconds: math.max(1200, 8000 - (_now - opened).inMilliseconds));
      if (chapter.empty case final empty?) {
        final nothing = await _hasNothing(chapter, patience: patience(), gone: gone);
        if (gone()) return;
        if (nothing != (stop == empty)) continue;
      }
      _shut(stop);
      final there = await _arrives(
        stop,
        patience: patience(),
        gone: gone,
        others: () => chapter.stops.any((s) => s != stop && _isThere(s)),
      );
      if (gone()) return;
      if (!there) continue;
      _learnShape(stop.spot, TourSpot.boxOf(stop.spot)!);
      _foot.value = 0;
      if (stop.live && !widget.tip) _opens = TourSpot.openOf(stop.spot)?..addListener(_onOpens);
      setState(() {
        _folded = false;
        _from = _open.value > 0 ? widget.light.value : null;
        _at = i;
        _between = false;
        _tried = false;
        _used = false;
        _finger = null;
        _elsewhere = null;
        _coming = null;
      });
      unawaited(_move.forward(from: 0));
      unawaited(_open.forward());
      _told = true;
      widget.onStop?.call(stop);
      _count();
      _perform(stop);
      return;
    }
    if (step > 0) {
      widget.onEnd(_told ? TourEnd.done : TourEnd.gaveWay);
    } else {
      unawaited(_go(_at)); // nothing before it is there: back to where we were
    }
  }

  void _next() {
    HapticFeedback.selectionClick();
    unawaited(_go(_at + 1));
  }

  /// They opened the item, or closed it again: what it shows comes first, the card steps aside.
  void _onOpens() {
    final open = _opens?.value ?? false;
    if (!mounted || open == _folded) return;
    setState(() => _folded = open);
    unawaited(open ? _foot.forward() : _foot.reverse());
    _count();
  }

  /// The light leaves the item as it was found: closed.
  void _letGo() {
    final item = _opens;
    _opens = null;
    item?.removeListener(_onOpens);
    if (item?.value ?? false) item!.value = false;
  }

  void _shut(TourStop stop) {
    if (widget.tip) return;
    final item = TourSpot.openOf(stop.spot);
    if (item?.value ?? false) item!.value = false;
  }

  /// Gives the stop its whole time (again), and more to an item that is open: there is more to read in it. A screen
  /// reader takes the time it needs.
  void _count() {
    if (_at < 0 || _between || _tried || MediaQuery.accessibleNavigationOf(context)) return;
    _time.duration = _folded ? const Duration(seconds: 25) : _stops[_at].$2.time;
    unawaited(_time.forward(from: 0));
  }

  /// Lets the item show by itself what it can do.
  void _perform(TourStop stop) {
    final show = TourSpot.showOf(stop.spot);
    if (show == null) return;
    final stage = _stage = TourStage(
      still: _still,
      light: () => widget.light.value?.outerRect,
      point: (hand) => setState(() => _finger = (hand, (_finger?.$2 ?? 0) + 1)),
      look: _lookAt,
    );
    Future<void> run() async {
      if (await stage.wait(AppMotion.long)) await show(stage);
    }

    run().catchError((Object e) => debugPrint('[tour] $e'));
  }

  /// The light goes from the item to [spot], which the item has just opened, or back.
  void _lookAt(Object? spot) {
    if (_elsewhere == spot || _between) return;
    setState(() {
      _from = widget.light.value;
      _elsewhere = spot;
      _shape = null;
    });
    unawaited(_move.forward(from: 0));
  }

  bool _back() {
    if (widget.tip) {
      widget.onEnd(TourEnd.done);
    } else if (_at <= 0) {
      widget.onEnd(TourEnd.skipped);
    } else {
      HapticFeedback.selectionClick();
      unawaited(_go(_at - 1, step: -1));
    }
    return true;
  }

  /// They did what the tip is about: a word of praise, and it is gone.
  Future<void> _onTried() async {
    if (_tried || _between) return;
    final turn = _turn;
    HapticFeedback.lightImpact();
    _time.stop();
    setState(() => _tried = true);
    await Future<void>.delayed(const Duration(milliseconds: 900));
    if (mounted && turn == _turn) unawaited(_go(_at + 1));
  }

  bool _inLight(Offset p) => widget.light.value?.contains(p) ?? false;

  void _onDown(PointerDownEvent e) {
    _down = e;
    _count();
    if (_at >= 0 && _stops[_at].$2.live && !_between && !_used && _inLight(e.position)) setState(() => _used = true);
  }

  void _onUp(PointerUpEvent e) {
    final down = _down;
    _down = null;
    _count();
    if (down == null || _at < 0 || _between) return;
    final stop = _stops[_at].$2;
    final by = e.position - down.position;
    final hand = TourHand.of(by, e.timeStamp - down.timeStamp);
    if (stop.live) {
      if (widget.tip && hand == stop.hand && _inLight(down.position)) unawaited(_onTried());
    } else if (stop.hand == TourHand.swipe && hand == TourHand.swipe && by.dx < 0) {
      _next(); // the page is moved by the tour itself: the swipe only takes it there sooner
    }
  }

  // ------------------------------------------------------------------------------------------ what is drawn

  @override
  Widget build(BuildContext context) {
    final stop = _at < 0 ? null : _stops[_at].$2;
    final live = stop != null && stop.live && !_between && !_tried;
    // An item that shows itself says when the finger moves; at the others it goes on and on.
    final shows = _stage != null;
    final hand = shows ? (_finger?.$1 ?? TourHand.none) : (_used ? TourHand.none : stop?.hand ?? TourHand.none);
    final pad = MediaQuery.paddingOf(context);
    return BlockSemantics(
      child: Material(
        type: MaterialType.transparency,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // The app underneath keeps quiet, except for the item in the light when it may be used.
            Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: _onDown,
              onPointerUp: _onUp,
              onPointerCancel: (_) => _down = null,
              child: _Gate(
                light: widget.light,
                open: live,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  excludeFromSemantics: true,
                  onTapUp: (d) {
                    if (!_between && _inLight(d.globalPosition)) _next();
                  },
                ),
              ),
            ),
            IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(painter: _ShadePainter(widget.light, _shade, _open)),
              ),
            ),
            if (!_between && !_tried && !_still && hand != TourHand.none)
              IgnorePointer(
                child: TourFinger(key: ValueKey((_at, _finger?.$2)), hand: hand, light: widget.light, once: shows),
              ),
            IgnorePointer(
              child: FadeTransition(
                opacity: _shade,
                child: AnimatedSwitcher(
                  duration: _still ? Duration.zero : AppMotion.short,
                  child: switch (_coming) {
                    null => const SizedBox.shrink(),
                    final chapter => TourChapterTitle(key: ObjectKey(chapter), chapter: chapter),
                  },
                ),
              ),
            ),
            if (stop != null)
              CustomSingleChildLayout(
                delegate: _CardPlace(
                  widget.light,
                  EdgeInsets.fromLTRB(AppSpacing.lg, pad.top + AppSpacing.sm, AppSpacing.lg, pad.bottom + AppSpacing.lg),
                  finger: !_still && stop.hand != TourHand.none && _elsewhere == null,
                  foot: _foot,
                  low: pad.bottom + AppBars.gap,
                ),
                child: IgnorePointer(
                  ignoring: _between,
                  child: AnimatedOpacity(
                    opacity: _between ? 0 : 1,
                    duration: _still ? Duration.zero : (_between ? AppMotion.short : AppMotion.medium),
                    child: Listener(
                      onPointerDown: (_) => _count(),
                      child: TourCard(
                        chapters: widget.chapters,
                        chapter: _stops[_at].$1,
                        stop: stop,
                        tip: widget.tip,
                        time: _time,
                        tried: _tried,
                        folded: _folded,
                        first: _at == 0,
                        last: _at == _stops.length - 1,
                        onNext: _next,
                        onBack: _back,
                        onSkip: () {
                          HapticFeedback.selectionClick();
                          widget.onEnd(TourEnd.skipped);
                        },
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Lets touches through to the app inside the light while it is [open].
class _Gate extends SingleChildRenderObjectWidget {
  const _Gate({required this.light, required this.open, super.child});

  final ValueListenable<RRect?> light;
  final bool open;

  @override
  _RenderGate createRenderObject(BuildContext context) => _RenderGate(light, open: open);

  @override
  void updateRenderObject(BuildContext context, _RenderGate gate) => gate
    ..light = light
    ..open = open;
}

class _RenderGate extends RenderProxyBox {
  _RenderGate(this.light, {required this.open});

  ValueListenable<RRect?> light;
  bool open;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      !(open && (light.value?.contains(position) ?? false)) && super.hitTest(result, position: position);
}

/// Puts the card under the light, or above it, or at the foot of the screen when the light leaves no room.
class _CardPlace extends SingleChildLayoutDelegate {
  _CardPlace(this.light, this.edge, {required this.finger, required this.foot, required this.low})
    : super(relayout: Listenable.merge([light, foot]));

  final ValueListenable<RRect?> light;
  final EdgeInsets edge;

  /// On its way to the foot of the screen, [low] above its edge: 1 is there.
  final Animation<double> foot;
  final double low;

  /// A finger is shown: on a small item it hangs out below, so the card leaves it room.
  final bool finger;

  static const _gap = 14.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints c) => BoxConstraints(
    maxWidth: math.min(420, c.maxWidth - edge.horizontal),
    maxHeight: (c.maxHeight - edge.vertical) * 0.6,
  );

  @override
  Offset getPositionForChild(Size size, Size card) {
    final top = edge.top;
    final bottom = size.height - edge.bottom - card.height;
    final l = light.value?.outerRect;
    final below = (l?.bottom ?? 0) + (finger && l != null && TourFinger.hangsOut(l) ? TourFinger.below : _gap);
    final above = (l?.top ?? 0) - _gap - card.height;
    final y = math.max(top, l == null ? bottom : (below <= bottom ? below : (above >= top ? above : bottom)));
    final down = AppMotion.standard.transform(foot.value);
    return Offset((size.width - card.width) / 2, y + (size.height - low - card.height - y) * down);
  }

  @override
  bool shouldRelayout(_CardPlace old) =>
      old.light != light || old.edge != edge || old.finger != finger || old.foot != foot || old.low != low;
}

class _ShadePainter extends CustomPainter {
  _ShadePainter(this.light, this.shade, this.open) : super(repaint: Listenable.merge([light, shade, open]));

  final ValueListenable<RRect?> light;
  final Animation<double> shade;
  final Animation<double> open;

  static const _depth = 0.76;

  @override
  void paint(Canvas canvas, Size size) {
    final dark = _depth * AppMotion.enter.transform(shade.value);
    final screen = Offset.zero & size;
    final paint = Paint()..color = Colors.black.withValues(alpha: dark);
    final at = light.value;
    final o = AppMotion.enter.transform(open.value);
    if (at == null || o == 0) {
      canvas.drawRect(screen, paint);
      return;
    }
    // It opens from a little inside its item.
    final hole = at.deflate((1 - o) * math.min(18, at.shortestSide * 0.2));
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(screen)
        ..addRRect(hole),
      paint,
    );
    if (o < 1) canvas.drawRRect(hole, Paint()..color = Colors.black.withValues(alpha: dark * (1 - o)));
    canvas
      ..drawRRect(
        hole.inflate(4),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6
          ..color = Colors.white.withValues(alpha: 0.14 * o),
      )
      ..drawRRect(
        hole.inflate(1),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = Colors.white.withValues(alpha: 0.92 * o),
      );
  }

  @override
  bool shouldRepaint(_ShadePainter old) => old.light != light;
}
