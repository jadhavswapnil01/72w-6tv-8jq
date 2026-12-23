import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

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

  /// The item's own shape: what is drawn as large as the item, and its corners.
  RenderBox? _shape;
  double _corner = 0;
  RRect? _from;
  PointerDownEvent? _down;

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
        for (final c in [_shade, _open, _move]) {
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
    // Taken down together with the app around it (a sign-out): nobody may think it is still showing.
    final end = widget.onEnd;
    scheduleMicrotask(() => end(TourEnd.gaveWay));
    _time.dispose();
    _ticker.dispose();
    _shade.dispose();
    _open.dispose();
    _move.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------------------------------------ where things are

  static bool _isThere(TourStop stop) {
    final item = TourSpot.boxOf(stop.spot);
    return item != null && TourSpot.placeOf(item) != null;
  }

  Rect get _screen => Offset.zero & MediaQuery.sizeOf(context);

  bool _onScreen(Rect r) {
    final seen = r.intersect(_screen);
    if (seen.width <= 0 || seen.height <= 0) return false;
    if (widget.tip) return true; // whoever offers it has looked
    return seen.width * seen.height >= 0.5 * math.min(r.width * r.height, _screen.width * _screen.height);
  }

  /// Clear of the bars at the top and the bottom, as far as the item can be scrolled.
  bool _clear(Rect r, BuildContext item) {
    if (Scrollable.maybeOf(item) == null) return true;
    final pad = MediaQuery.paddingOf(context);
    final top = pad.top + AppBars.topHeight + AppBars.gap;
    final bottom = _screen.bottom - pad.bottom - AppBars.bottomHeight - AppBars.gap;
    return r.top >= top && (r.bottom <= bottom || r.height > bottom - top);
  }

  /// Looks for what gives the item its shape: the first thing inside it, nearly as large, that has corners.
  void _learnShape(RenderBox item) {
    _shape = item;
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
      final item = TourSpot.boxOf(_elsewhere ?? _stops[_at].$2.spot); // built anew
      if (item == null || !item.attached || !item.hasSize) return null;
      _learnShape(item);
    }
    final r = TourSpot.placeOf(_shape!);
    if (r == null) return null;
    final lit = r.inflate(_air).intersect(_screen.deflate(4));
    return lit.isEmpty ? null : RRect.fromRectAndRadius(lit, Radius.circular(math.min(_corner + _air, lit.shortestSide / 2)));
  }

  /// Every frame: the light goes where its item is.
  void _onFrame(Duration now) {
    _now = now;
    if (!widget.onTop()) {
      widget.onEnd(_tried ? TourEnd.done : TourEnd.gaveWay); // what they tried may have opened a page
      return;
    }
    final to = _around();
    if (to == null) return;
    final t = AppMotion.standard.transform(_move.value);
    widget.light.value = _from == null || t >= 1 ? to : RRect.lerp(_from, to, t);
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

  /// Waits until the item of [spot] is on screen and at rest. One that never rests counts as there: the light follows it.
  Future<bool> _arrives(Object spot, {required Duration patience, required bool Function() gone}) async {
    final since = _now;
    Rect? last;
    var still = 0;
    var scrolled = false;
    while (_now - since < patience) {
      await SchedulerBinding.instance.endOfFrame;
      if (gone()) return false;
      final item = TourSpot.boxOf(spot);
      final r = item == null ? null : TourSpot.placeOf(item);
      if (r == null) {
        still = 0;
        last = null;
        continue;
      }
      final where = TourSpot.find(spot)!;
      if (!widget.tip && !scrolled && !_clear(r, where)) {
        scrolled = true;
        await Scrollable.ensureVisible(
          where,
          alignment: _restAt,
          duration: _still ? Duration.zero : AppMotion.long,
          curve: AppMotion.standard,
        );
        if (gone()) return false;
        continue;
      }
      still = last != null && (r.topLeft - last.topLeft).distance < 0.5 && r.size == last.size ? still + 1 : 0;
      last = r;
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
    var tab = _at >= 0 ? _stops[_at].$1 : null;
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
      // What a tab brings first may still be loading, unless something else of it is there already.
      final fresh = tab != chapter && !chapter.stops.any((s) => s != stop && _isThere(s));
      final patience = Duration(milliseconds: fresh ? 4000 : 1200);
      tab = chapter;
      if (chapter.empty case final empty?) {
        final nothing = await _hasNothing(chapter, patience: patience, gone: gone);
        if (gone()) return;
        if (nothing != (stop == empty)) continue;
      }
      final there = await _arrives(stop.spot, patience: patience, gone: gone);
      if (gone()) return;
      if (!there) continue;
      _learnShape(TourSpot.boxOf(stop.spot)!);
      setState(() {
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

  /// Gives the stop its whole time (again). A screen reader takes the time it needs.
  void _count() {
    if (_at < 0 || _between || _tried || MediaQuery.accessibleNavigationOf(context)) return;
    _time.duration = _stops[_at].$2.time;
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
            if (_coming case final chapter?)
              IgnorePointer(
                child: FadeTransition(opacity: _shade, child: TourChapterTitle(chapter: chapter)),
              ),
            if (stop != null)
              CustomSingleChildLayout(
                delegate: _CardPlace(
                  widget.light,
                  EdgeInsets.fromLTRB(AppSpacing.lg, pad.top + AppSpacing.sm, AppSpacing.lg, pad.bottom + AppSpacing.lg),
                  finger: !_still && stop.hand != TourHand.none && _elsewhere == null,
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
  _CardPlace(this.light, this.edge, {required this.finger}) : super(relayout: light);

  final ValueListenable<RRect?> light;
  final EdgeInsets edge;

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
    final y = l == null ? bottom : (below <= bottom ? below : (above >= top ? above : bottom));
    return Offset((size.width - card.width) / 2, math.max(top, y));
  }

  @override
  bool shouldRelayout(_CardPlace old) => old.light != light || old.edge != edge || old.finger != finger;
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
