import 'package:flutter/widgets.dart';

/// Tells a screen when another screen opens over it and when it is back on top (just after the
/// one over it starts closing), e.g. to bring the keyboard back for an unfinished message.
/// Focus itself is let go when the screen is covered (see `DropFocusOnPush`).
class RouteCover extends StatefulWidget {
  const RouteCover({super.key, required this.child, this.onCovered, this.onUncovered});

  final Widget child;
  final VoidCallback? onCovered;
  final VoidCallback? onUncovered;

  @override
  State<RouteCover> createState() => _RouteCoverState();
}

class _RouteCoverState extends State<RouteCover> {
  bool _covered = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final covered = !(ModalRoute.isCurrentOf(context) ?? true);
    if (covered == _covered) return;
    _covered = covered;
    if (covered) {
      widget.onCovered?.call();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_covered) widget.onUncovered?.call();
      });
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
