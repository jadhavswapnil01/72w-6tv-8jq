import 'package:flutter/widgets.dart';

import '../theme/tokens.dart';

enum BarMotion { none, hideInstantly, slideIn }

/// Hiding is instant (the bar must never ride on top of the keyboard); showing slides in.
BarMotion barMotion({required bool wasHidden, required bool hidden}) {
  if (!wasHidden && hidden) return BarMotion.hideInstantly;
  if (wasHidden && !hidden) return BarMotion.slideIn;
  return BarMotion.none;
}

/// Shows [child] (the bottom bar) unless the keyboard is open or [visible] is false.
/// [keyboardOpen] must be read above the Scaffold, which strips the keyboard inset from
/// its body's MediaQuery.
class KeyboardAwareBar extends StatefulWidget {
  const KeyboardAwareBar({
    super.key,
    required this.keyboardOpen,
    this.visible = true,
    required this.child,
  });

  final bool keyboardOpen;
  final bool visible;
  final Widget child;

  @override
  State<KeyboardAwareBar> createState() => _KeyboardAwareBarState();
}

class _KeyboardAwareBarState extends State<KeyboardAwareBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: AppMotion.medium,
    value: 1,
  );
  late final Animation<Offset> _offset = Tween<Offset>(
    begin: const Offset(0, 1.2),
    end: Offset.zero,
  ).animate(CurvedAnimation(parent: _controller, curve: AppMotion.enter));
  late bool _hidden = _isHidden;

  bool get _isHidden => widget.keyboardOpen || !widget.visible;

  @override
  void didUpdateWidget(covariant KeyboardAwareBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final hidden = _isHidden;
    switch (barMotion(wasHidden: _hidden, hidden: hidden)) {
      case BarMotion.hideInstantly:
        _controller.value = 0;
      case BarMotion.slideIn:
        _controller.forward(from: 0);
      case BarMotion.none:
        break;
    }
    _hidden = hidden;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_hidden) return const SizedBox.shrink();
    return SlideTransition(position: _offset, child: widget.child);
  }
}
