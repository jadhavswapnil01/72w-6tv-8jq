import 'package:material_ui/material_ui.dart';

/// Three dots that rise and brighten in turn after "typing" (spec §5.21). Still under reduced motion.
class TypingDots extends StatefulWidget {
  const TypingDots({super.key, required this.color, this.size = 4});

  final Color color;
  final double size;

  @override
  State<TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<TypingDots>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.stop();
      _c.value = 0.5;
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    return ExcludeSemantics(
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) => Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (var i = 0; i < 3; i++) ...[
              if (i > 0) SizedBox(width: s * 0.6),
              _dot(i, s),
            ],
          ],
        ),
      ),
    );
  }

  /// Each dot peaks a third of a cycle after the one before it.
  Widget _dot(int i, double s) {
    final phase = (_c.value - i / 3) % 1.0;
    final t = phase < 0.5
        ? Curves.easeInOut.transform(phase * 2)
        : Curves.easeInOut.transform((1 - phase) * 2);
    return Transform.translate(
      offset: Offset(0, -t * s * 0.5),
      child: Container(
        width: s,
        height: s,
        decoration: BoxDecoration(
          color: widget.color.withValues(alpha: 0.35 + 0.65 * t),
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}
