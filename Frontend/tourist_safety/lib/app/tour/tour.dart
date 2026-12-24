import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import 'tour_hand.dart';
import 'tour_overlay.dart';

/// What the finger shows at a stop.
enum TourHand {
  none,
  tap,
  swipe,
  hold;

  /// What a touch was that moved by [by] and took [time].
  static TourHand of(Offset by, Duration time) {
    if (by.dx.abs() >= 48 && by.dx.abs() > by.dy.abs() * 1.5) return swipe;
    if (by.distance > 18) return none;
    return time < const Duration(milliseconds: 480) ? tap : hold;
  }
}

/// One thing the tour points at: a title, and at most twelve words more.
@immutable
class TourStop {
  const TourStop(
    this.spot, {
    required this.title,
    required this.text,
    this.points = const [],
    this.hand = TourHand.none,
    this.live = false,
    this.time = const Duration(seconds: 10),
    this.grace = const Duration(milliseconds: 500),
    this.before,
  });

  /// Names the [TourSpot] around the item.
  final Object spot;
  final String title;
  final String text;

  /// What is said with an icon and a few words each.
  final List<(IconData, String)> points;
  final TourHand hand;

  /// The item works while its light is on: it can be opened, closed or swiped without leaving the tour.
  final bool live;

  /// How long the stop stays before the tour goes on by itself. Every touch gives it the whole time again.
  final Duration time;

  /// How much longer than for the other items of its tab the tour waits for this one, before it goes on without it.
  final Duration grace;

  /// Brings the item up before the stop shows (the right section of a tab). Does nothing when it is up already.
  final VoidCallback? before;
}

/// The stops of one tab.
@immutable
class TourChapter {
  const TourChapter({
    required this.tab,
    required this.title,
    required this.icon,
    required this.stops,
    this.empty,
    this.loading = 'Getting it ready',
  });

  final int tab;
  final String title;
  final IconData icon;
  final List<TourStop> stops;

  /// What is being done while the tab is not there yet.
  final String loading;

  /// What the tab says while it has nothing in it yet; shown instead of [stops].
  final TourStop? empty;
}

/// How a tour ended.
enum TourEnd {
  /// Every stop was shown.
  done,

  /// "Skip", or the phone's back button at the first stop.
  skipped,

  /// Something more important came up (another page, an SOS), or none of its items was there.
  gaveWay,
}

/// What an item does by itself while the tour's light is on it. Once [TourStage.on] is false the light has gone: the
/// show stops and leaves everything as it was.
typedef TourShow = Future<void> Function(TourStage stage);

/// What a [TourShow] has to work with.
class TourStage {
  TourStage({
    required this.still,
    required Rect? Function() light,
    required ValueChanged<TourHand> point,
    required ValueChanged<Object?> look,
  }) : _light = light,
       _point = point,
       _look = look;

  /// Less motion is asked for: show how it ends, not the way there.
  final bool still;
  final Rect? Function() _light;
  final ValueChanged<TourHand> _point;
  final ValueChanged<Object?> _look;
  Completer<bool>? _waiting;
  Timer? _timer;
  bool _on = true;

  bool get on => _on;

  /// Lets [time] pass; false when the light went away meanwhile.
  Future<bool> wait(Duration time) {
    if (!_on) return Future.value(false);
    final done = _waiting = Completer<bool>();
    _timer = Timer(time, () {
      _waiting = null;
      done.complete(true);
    });
    return done.future;
  }

  /// The finger makes one [hand] and is ready when it has worked: tapped, held long enough, swiped across.
  Future<bool> finger(TourHand hand) {
    if (!_on) return Future.value(false);
    _point(hand);
    return wait(still ? const Duration(milliseconds: 400) : TourFinger.works(hand));
  }

  /// Where the finger points, in the window.
  Offset? get tip {
    final l = _light();
    return l == null ? null : TourFinger.tipOn(l);
  }

  /// Moves the light to what the item has just opened; null brings it back.
  void look(Object? spot) {
    if (_on) _look(spot);
  }

  /// The light goes on: whatever waits is told so.
  void leave() {
    _on = false;
    _timer?.cancel();
    final waiting = _waiting;
    _waiting = null;
    waiting?.complete(false);
  }
}

/// Marks [child] as something the tour can point at.
class TourSpot extends StatefulWidget {
  const TourSpot(this.spot, {super.key, this.ready = true, this.show, this.open, required this.child});

  final Object spot;

  /// False while there is nothing to see in it yet: the tour passes it over, and comes back to it later.
  final bool ready;

  /// What it does by itself while it is pointed at.
  final TourShow? show;

  /// For an item that opens in place: whether it is open. The tour makes room for it, and closes it when it goes on.
  final ValueNotifier<bool>? open;
  final Widget child;

  static final _here = <Object, List<_TourSpotState>>{};

  /// Called whenever an item comes or goes.
  static VoidCallback? onChange;

  static _TourSpotState? _of(Object spot) => _here[spot]?.lastOrNull;

  /// Where [spot] is in the app now; null while nothing carries it.
  static BuildContext? find(Object spot) => _of(spot)?.context;

  static TourShow? showOf(Object spot) => _of(spot)?.widget.show;

  static ValueNotifier<bool>? openOf(Object spot) => _of(spot)?.widget.open;

  /// The item of [spot]; null while it is not there or its part of the app is hidden.
  static RenderBox? boxOf(Object spot) {
    final context = find(spot);
    if (context == null || !context.mounted || !TickerMode.getValuesNotifier(context).value.enabled) return null;
    final box = context.findRenderObject();
    return box is RenderBox ? box : null;
  }

  /// Where [box] is in the window.
  static Rect? placeOf(RenderBox box) {
    if (!box.attached || !box.hasSize || box.size.isEmpty) return null;
    final r = MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);
    return r.isFinite && !r.isEmpty ? r : null; // a page kept alive out of sight has no place at all
  }

  @override
  State<TourSpot> createState() => _TourSpotState();
}

class _TourSpotState extends State<TourSpot> {
  void _come() {
    if (!widget.ready) return;
    TourSpot._here.putIfAbsent(widget.spot, () => []).add(this);
    TourSpot.onChange?.call();
  }

  void _go(TourSpot from) {
    if (TourSpot._here[from.spot]?.remove(this) ?? false) TourSpot.onChange?.call();
  }

  @override
  void initState() {
    super.initState();
    _come();
  }

  @override
  void didUpdateWidget(TourSpot old) {
    super.didUpdateWidget(old);
    if (old.spot == widget.spot && old.ready == widget.ready) return;
    _go(old);
    _come();
  }

  @override
  void dispose() {
    _go(widget);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The app's guided tour: one run through the tabs. A light rests on one item after the other and stays on it when it
/// moves; a finger shows what to do with it. It goes on by itself, or with "Next".
abstract final class Tour {
  static final _showing = ValueNotifier<bool>(false);
  static final _light = ValueNotifier<RRect?>(null);
  static bool Function()? _back;

  /// True while a tour is on screen.
  static ValueListenable<bool> get showing => _showing;

  /// Where the light is, in the window; null while it is off.
  static ValueListenable<RRect?> get light => _light;

  /// The phone's back button: the stop before, or the end of the tour. False when no tour is showing.
  static bool back() => _back?.call() ?? false;

  /// Shows [chapters] one after the other; [openTab] brings up a tab (and does nothing when it is up). Stops whose item
  /// is not on screen are passed over. [onStop] hears of every stop that was really shown.
  static Future<TourEnd> play(
    BuildContext context,
    List<TourChapter> chapters, {
    required ValueChanged<int> openTab,
    ValueChanged<TourStop>? onStop,
  }) => _run(context, chapters, openTab: openTab, onStop: onStop);

  /// One thing by itself, where the traveller is anyway. [TourEnd.skipped] means: no more of these.
  static Future<TourEnd> tip(BuildContext context, TourStop stop, {ValueChanged<TourStop>? onStop}) => _run(
    context,
    [
      TourChapter(tab: 0, title: 'Good to know', icon: Iconsax.lamp_on, stops: [stop]),
    ],
    openTab: (_) {},
    onStop: onStop,
    tip: true,
  );

  static Future<TourEnd> _run(
    BuildContext context,
    List<TourChapter> chapters, {
    required ValueChanged<int> openTab,
    ValueChanged<TourStop>? onStop,
    bool tip = false,
  }) {
    final overlay = Overlay.of(context, rootOverlay: true);
    final page = ModalRoute.of(context);
    final done = Completer<TourEnd>();
    late final OverlayEntry entry;
    void end(TourEnd how) {
      if (done.isCompleted) return;
      entry
        ..remove()
        ..dispose();
      _back = null;
      _light.value = null;
      _showing.value = false;
      done.complete(how);
    }

    entry = OverlayEntry(
      builder: (_) => TourOverlay(
        chapters: chapters,
        tip: tip,
        openTab: openTab,
        onStop: onStop,
        onEnd: end,
        onTop: () => page?.isCurrent ?? true,
        onBack: (back) => _back = back,
        light: _light,
      ),
    );
    FocusManager.instance.primaryFocus?.unfocus();
    _showing.value = true;
    overlay.insert(entry);
    return done.future;
  }
}
