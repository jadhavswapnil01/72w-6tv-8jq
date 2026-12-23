import 'package:material_ui/material_ui.dart';

import '../../../app/theme/tokens.dart';

/// What belongs to an answer builds itself under the words once they are all there: each part grows to its height and
/// fades in, the next one a moment later. Nothing moves in an answer that was there before.
class BuildIn extends StatefulWidget {
  const BuildIn({super.key, required this.since, this.place = 0, required this.child});

  /// When the parts came; null for an answer that was there before.
  final DateTime? since;

  /// Which part this is: each begins a moment after the one above it.
  final int place;
  final Widget child;

  @override
  State<BuildIn> createState() => _BuildInState();
}

class _BuildInState extends State<BuildIn> with SingleTickerProviderStateMixin {
  static const _apart = Duration(milliseconds: 120);
  static const _takes = Duration(milliseconds: 360);

  late final Duration _whole = _apart * widget.place + _takes;

  /// A list builds a part again when it scrolls back into view: it goes on where it would be by now.
  late final _c = AnimationController(vsync: this, duration: _whole, value: _gone);
  late final Animation<double> _in = CurvedAnimation(
    parent: _c,
    curve: Interval(1 - _takes.inMicroseconds / _whole.inMicroseconds, 1, curve: AppMotion.enter),
  );

  double get _gone => widget.since == null
      ? 1
      : (DateTime.now().difference(widget.since!).inMicroseconds / _whole.inMicroseconds).clamp(0.0, 1.0);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.value = 1;
    } else if (_c.value < 1 && !_c.isAnimating) {
      _c.forward();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.since == null
      ? widget.child
      : AnimatedBuilder(
          animation: _c,
          child: FadeTransition(opacity: _in, child: widget.child),
          builder: (context, child) => ClipRect(
            // Shadows are whole again once it stands.
            clipBehavior: _c.isCompleted ? Clip.none : Clip.hardEdge,
            child: Align(alignment: Alignment.topLeft, heightFactor: _in.value, child: child),
          ),
        );
}
