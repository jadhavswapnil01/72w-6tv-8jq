// lib/core/ui/motion.dart
//
// The app's small motions, so every screen moves the same way:
//
//   Entrance     content arriving on a screen: fades in and rises a few pixels, in reading order
//                (order 0 first, 45 ms apart). Plays once; a rebuild does not replay it.
//   EntranceScope  put above a long or lazy list: items built after the screen has settled
//                (scrolled into view later) appear at once instead of animating one by one.
//   PressScale   a card that gives under the finger (0.97) and springs back; scrolling cancels it.
//   SwapFade     one piece of content replacing another (loading -> loaded, empty -> list):
//                cross-fade with a slight scale, the new one on top.
//
// "Remove animations" in Android's accessibility settings turns all of them off: the end state
// appears at once. None of them carries meaning on its own.
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';

/// Marks a screen's first moments: [Entrance]s below it animate only while it is new.
class EntranceScope extends StatefulWidget {
  const EntranceScope({super.key, required this.child, this.window = const Duration(milliseconds: 900)});

  final Widget child;

  /// How long after the scope appears its entrances still play.
  final Duration window;

  @override
  State<EntranceScope> createState() => _EntranceScopeState();
}

class _EntranceScopeState extends State<EntranceScope> {
  final _born = Stopwatch()..start();

  @override
  Widget build(BuildContext context) =>
      _EntranceWindow(open: () => _born.elapsed < widget.window, child: widget.child);
}

class _EntranceWindow extends InheritedWidget {
  const _EntranceWindow({required this.open, required super.child});

  final bool Function() open;

  @override
  bool updateShouldNotify(_EntranceWindow oldWidget) => false;
}

class Entrance extends StatefulWidget {
  const Entrance({super.key, required this.child, this.order = 0, this.rise = 14, this.from = Offset.zero});

  final Widget child;

  /// Position in its group: later items start a little later (capped, so a long list does not drag).
  final int order;

  /// Pixels it rises from.
  final double rise;

  /// A sideways start instead (for rows that slide in from an edge); added to [rise].
  final Offset from;

  @override
  State<Entrance> createState() => _EntranceState();
}

class _EntranceState extends State<Entrance> with SingleTickerProviderStateMixin {
  AnimationController? _c;
  late final Animation<double> _t;

  static const _step = Duration(milliseconds: 45);
  static const _maxOrder = 8;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_c != null) return;
    final window = context.getInheritedWidgetOfExactType<_EntranceWindow>();
    final still = MediaQuery.disableAnimationsOf(context) || (window != null && !window.open());
    // The stagger is the start of an Interval, not a timer: nothing is left pending when the screen goes.
    final delay = _step * widget.order.clamp(0, _maxOrder);
    final total = delay + AppMotion.long;
    final c = AnimationController(vsync: this, duration: total, value: still ? 1 : 0);
    _c = c;
    _t = CurvedAnimation(
      parent: c,
      curve: Interval(delay.inMicroseconds / total.inMicroseconds, 1, curve: AppMotion.enter),
    );
    if (!still) c.forward();
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _t,
        child: widget.child,
        builder: (context, child) {
          final v = _t.value;
          if (v >= 1) return child!;
          final left = 1 - v;
          return Opacity(
            opacity: v,
            child: Transform.translate(
              offset: Offset(widget.from.dx * left, widget.rise * left + widget.from.dy * left),
              child: child,
            ),
          );
        },
      );
}

/// Gives under the finger. Does not take the tap: the child's own InkWell still gets it.
class PressScale extends StatefulWidget {
  const PressScale({super.key, required this.child, this.scale = 0.97});

  final Widget child;
  final double scale;

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale> {
  bool _down = false;
  Offset? _start;

  void _set(bool v) {
    if (_down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return widget.child;
    return Listener(
      onPointerDown: (e) {
        _start = e.position;
        _set(true);
      },
      onPointerMove: (e) {
        if (_start != null && (e.position - _start!).distance > 10) _set(false);
      },
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(
        scale: _down ? widget.scale : 1,
        duration: _down ? const Duration(milliseconds: 90) : AppMotion.medium,
        curve: _down ? Curves.easeOut : Curves.easeOutBack,
        child: widget.child,
      ),
    );
  }
}

/// One content replacing another. Give each state's child its own key.
class SwapFade extends StatelessWidget {
  const SwapFade({super.key, required this.child, this.alignment = Alignment.topCenter});

  final Widget child;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
        duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.medium,
        switchInCurve: AppMotion.enter,
        switchOutCurve: AppMotion.exit,
        layoutBuilder: (current, previous) => Stack(
          alignment: alignment,
          children: [...previous, ?current],
        ),
        transitionBuilder: (child, a) => FadeTransition(
          opacity: a,
          child: ScaleTransition(scale: Tween(begin: 0.98, end: 1.0).animate(a), child: child),
        ),
        child: child,
      );
}

/// A number that counts to its new value instead of jumping (scores, counts).
class CountUp extends StatelessWidget {
  const CountUp({super.key, required this.value, this.style, this.suffix = ''});

  final int value;
  final TextStyle? style;
  final String suffix;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(end: value.toDouble()),
        duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 700),
        curve: AppMotion.enter,
        builder: (context, v, _) => Text('${v.round()}$suffix', style: style),
      );
}

/// Wraps each of [children] in an [Entrance], in order.
List<Widget> staggered(Iterable<Widget> children, {int start = 0}) => [
      for (final (i, c) in children.indexed) Entrance(order: start + i, child: c),
    ];
