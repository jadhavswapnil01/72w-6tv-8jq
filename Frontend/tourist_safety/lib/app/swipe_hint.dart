import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'theme/tokens.dart';

/// A full-screen hint that teaches a sideways swipe by showing it, not by pointing at a control.
///
/// A small phone in the middle shows two pages ([left] and [right]); a finger sweeps across and the pages
/// follow. The user can try it right there: a real swipe on the hint switches the page for them
/// ([onSwiped]) and closes it. "Got it" closes it too. Completes when the hint is gone.
Future<void> showSwipeHint(
  BuildContext context, {
  required String left,
  required String right,
  required String title,
  required String body,
  IconData leftIcon = Icons.auto_awesome_rounded,
  IconData rightIcon = Icons.chat_bubble_outline_rounded,
  void Function(bool towardsRight)? onSwiped,
}) {
  final overlay = Overlay.of(context, rootOverlay: true);
  final done = Completer<void>();
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (context) => _SwipeHint(
      left: left,
      right: right,
      leftIcon: leftIcon,
      rightIcon: rightIcon,
      title: title,
      body: body,
      onSwiped: onSwiped,
      onClosed: () {
        entry.remove();
        if (!done.isCompleted) done.complete();
      },
    ),
  );
  overlay.insert(entry);
  return done.future;
}

class _SwipeHint extends StatefulWidget {
  const _SwipeHint({
    required this.left,
    required this.right,
    required this.leftIcon,
    required this.rightIcon,
    required this.title,
    required this.body,
    required this.onSwiped,
    required this.onClosed,
  });

  final String left;
  final String right;
  final IconData leftIcon;
  final IconData rightIcon;
  final String title;
  final String body;
  final void Function(bool towardsRight)? onSwiped;
  final VoidCallback onClosed;

  @override
  State<_SwipeHint> createState() => _SwipeHintState();
}

class _SwipeHintState extends State<_SwipeHint> with TickerProviderStateMixin {
  /// In and out of the whole hint.
  late final AnimationController _shown = AnimationController(vsync: this, duration: AppMotion.medium);

  /// The demonstration loop: swipe to the right page, rest, swipe back, rest.
  late final AnimationController _loop = AnimationController(vsync: this, duration: const Duration(milliseconds: 3200));

  /// The user's own drag, -1 (fully to the right page) .. 1.
  double _drag = 0;
  bool _dragging = false;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _shown.forward();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _loop
        ..stop()
        ..value = 0.3;
      _shown.value = 1;
    } else if (!_loop.isAnimating) {
      _loop.repeat();
    }
  }

  @override
  void dispose() {
    _shown.dispose();
    _loop.dispose();
    super.dispose();
  }

  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      widget.onClosed();
      return;
    }
    await _shown.reverse();
    widget.onClosed();
  }

  /// 0 = left page in view, 1 = right page in view, from the demonstration loop.
  double get _demo {
    final t = _loop.value;
    double ease(double a, double b) => Curves.easeInOutCubic.transform(((t - a) / (b - a)).clamp(0.0, 1.0));
    if (t < 0.15) return 0;
    if (t < 0.45) return ease(0.15, 0.45);
    if (t < 0.65) return 1;
    if (t < 0.95) return 1 - ease(0.65, 0.95);
    return 0;
  }

  void _onDragUpdate(DragUpdateDetails d, double width) {
    setState(() {
      _dragging = true;
      _drag = (_drag + (d.primaryDelta ?? 0) / (width * 0.5)).clamp(-1.0, 1.0);
    });
  }

  void _onDragEnd(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    final swiped = _drag.abs() > 0.35 || v.abs() > 600;
    final towardsRight = (_drag != 0 ? _drag : -v) < 0; // finger moving left reveals the right page
    setState(() {
      _dragging = false;
      _drag = 0;
    });
    if (!swiped) return;
    HapticFeedback.selectionClick();
    widget.onSwiped?.call(towardsRight);
    unawaited(_close());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final size = MediaQuery.sizeOf(context);
    return FadeTransition(
      opacity: CurvedAnimation(parent: _shown, curve: AppMotion.standard),
      child: Material(
        color: Colors.black.withValues(alpha: 0.78),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragUpdate: (d) => _onDragUpdate(d, size.width),
          onHorizontalDragEnd: _onDragEnd,
          child: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 380),
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.xl),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ScaleTransition(
                        scale: Tween(begin: 0.92, end: 1.0)
                            .animate(CurvedAnimation(parent: _shown, curve: AppMotion.enter)),
                        child: AnimatedBuilder(
                          animation: _loop,
                          builder: (context, _) {
                            // The user's drag wins over the demonstration while a finger is down.
                            final p = _dragging ? (-_drag).clamp(0.0, 1.0) : _demo;
                            return _Phone(
                              progress: p,
                              left: widget.left,
                              right: widget.right,
                              leftIcon: widget.leftIcon,
                              rightIcon: widget.rightIcon,
                              hand: !_dragging,
                              handT: _loop.value,
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xl),
                      Text(
                        widget.title,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleLarge?.copyWith(color: Colors.white, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      Text(
                        widget.body,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(color: Colors.white70, height: 1.45),
                      ),
                      const SizedBox(height: AppSpacing.xl),
                      FilledButton(
                        onPressed: () {
                          HapticFeedback.selectionClick();
                          unawaited(_close());
                        },
                        style: FilledButton.styleFrom(
                          backgroundColor: scheme.primary,
                          foregroundColor: scheme.onPrimary,
                          minimumSize: const Size(160, 48),
                        ),
                        child: const Text('Got it'),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      Text(
                        'Or try it: swipe anywhere',
                        style: theme.textTheme.labelMedium?.copyWith(color: Colors.white54),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A small phone whose screen holds the two pages side by side, scrolled by [progress].
class _Phone extends StatelessWidget {
  const _Phone({
    required this.progress,
    required this.left,
    required this.right,
    required this.leftIcon,
    required this.rightIcon,
    required this.hand,
    required this.handT,
  });

  final double progress;
  final String left;
  final String right;
  final IconData leftIcon;
  final IconData rightIcon;
  final bool hand;
  final double handT;

  static const _w = 200.0;
  static const _h = 260.0;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // The finger moves the way the pages move: leftwards to bring in the right page, back again after.
    final t = handT;
    final going = t >= 0.1 && t < 0.5;
    final coming = t >= 0.6 && t < 1.0;
    final handVisible = hand && (going || coming);
    final handX = going ? 1 - progress : (coming ? 1 - progress : (progress > 0.5 ? 0.0 : 1.0));
    return ExcludeSemantics(
      child: SizedBox(
        width: _w + 24,
        height: _h + 24,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            Container(
              width: _w,
              height: _h,
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: scheme.surface,
                borderRadius: BorderRadius.circular(28),
                border: Border.all(color: Colors.white24, width: 2),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(22),
                child: Column(
                  children: [
                    _MiniSwitch(left: left, right: right, progress: progress),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, box) => Stack(
                          children: [
                            Positioned(
                              left: -progress * box.maxWidth,
                              top: 0,
                              bottom: 0,
                              width: box.maxWidth,
                              child: _MiniPage(icon: leftIcon, label: left, bubbles: const [0.7, 0.45, 0.6], tint: scheme.primary),
                            ),
                            Positioned(
                              left: (1 - progress) * box.maxWidth,
                              top: 0,
                              bottom: 0,
                              width: box.maxWidth,
                              child: _MiniPage(icon: rightIcon, label: right, bubbles: const [0.55, 0.8, 0.4], tint: scheme.tertiary),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (handVisible)
              Positioned(
                left: 40 + handX * (_w - 80),
                top: _h * 0.55,
                child: Transform.rotate(
                  angle: -math.pi / 12,
                  child: const Icon(Icons.touch_app_rounded, size: 44, color: Colors.white),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _MiniSwitch extends StatelessWidget {
  const _MiniSwitch({required this.left, required this.right, required this.progress});

  final String left;
  final String right;
  final double progress;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.labelSmall;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
      child: Container(
        height: 26,
        decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: AppRadii.pillAll),
        child: LayoutBuilder(
          builder: (context, box) => Stack(
            children: [
              Positioned(
                left: progress * box.maxWidth / 2,
                top: 2,
                bottom: 2,
                width: box.maxWidth / 2,
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  decoration: BoxDecoration(color: scheme.primary, borderRadius: AppRadii.pillAll),
                ),
              ),
              Row(
                children: [
                  for (final (i, label) in [left, right].indexed)
                    Expanded(
                      child: Center(
                        child: Text(
                          label,
                          style: style?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: Color.lerp(
                              scheme.onSurfaceVariant,
                              scheme.onPrimary,
                              i == 0 ? 1 - progress : progress,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniPage extends StatelessWidget {
  const _MiniPage({required this.icon, required this.label, required this.bubbles, required this.tint});

  final IconData icon;
  final String label;
  final List<double> bubbles;
  final Color tint;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(color: tint.withValues(alpha: 0.15), shape: BoxShape.circle),
                child: Icon(icon, size: 15, color: tint),
              ),
              const SizedBox(width: 8),
              Text(label, style: Theme.of(context).textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700)),
            ],
          ),
          const SizedBox(height: 12),
          for (final (i, w) in bubbles.indexed)
            Align(
              alignment: i.isOdd ? Alignment.centerRight : Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: w,
                child: Container(
                  height: 22,
                  margin: const EdgeInsets.only(bottom: 8),
                  decoration: BoxDecoration(
                    color: i.isOdd ? tint.withValues(alpha: 0.22) : scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(11),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
