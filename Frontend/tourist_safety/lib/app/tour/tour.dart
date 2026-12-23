import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'tour_overlay.dart';

/// What the finger shows at a stop.
enum TourHand { none, tap, swipe, hold }

/// One thing the tour points at: a title, and at most twelve words more.
@immutable
class TourStop {
  const TourStop(
    this.spot, {
    required this.title,
    required this.text,
    this.hand = TourHand.none,
    this.tryIt = false,
    this.before,
  });

  /// Names the [TourSpot] around the item.
  final Object spot;
  final String title;
  final String text;
  final TourHand hand;

  /// The item can be swiped right here: the page gets the swipe, and the tour goes on.
  final bool tryIt;

  /// Brings the item up before the stop shows (the right section of a tab). Does nothing when it is up already.
  final VoidCallback? before;
}

/// The stops of one tab.
@immutable
class TourChapter {
  const TourChapter({required this.tab, required this.title, required this.icon, required this.stops});

  final int tab;
  final String title;
  final IconData icon;
  final List<TourStop> stops;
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

/// Marks [child] as something the tour can point at.
class TourSpot extends StatefulWidget {
  const TourSpot(this.spot, {super.key, required this.child});

  final Object spot;
  final Widget child;

  static final _here = <Object, List<State<TourSpot>>>{};

  /// Where [spot] is in the app now; null while nothing carries it.
  static BuildContext? find(Object spot) => _here[spot]?.lastOrNull?.context;

  @override
  State<TourSpot> createState() => _TourSpotState();
}

class _TourSpotState extends State<TourSpot> {
  @override
  void initState() {
    super.initState();
    TourSpot._here.putIfAbsent(widget.spot, () => []).add(this);
  }

  @override
  void didUpdateWidget(TourSpot old) {
    super.didUpdateWidget(old);
    if (old.spot == widget.spot) return;
    TourSpot._here[old.spot]?.remove(this);
    TourSpot._here.putIfAbsent(widget.spot, () => []).add(this);
  }

  @override
  void dispose() {
    TourSpot._here[widget.spot]?.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The app's guided tour: one run through the tabs. A light rests on one item after the other and stays on it when it
/// moves; a finger shows what to do with it.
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
  /// is not on screen are skipped. [onShown] runs once the first stop is really on screen.
  static Future<TourEnd> play(
    BuildContext context,
    List<TourChapter> chapters, {
    required ValueChanged<int> openTab,
    VoidCallback? onShown,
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
        openTab: openTab,
        onShown: onShown,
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
