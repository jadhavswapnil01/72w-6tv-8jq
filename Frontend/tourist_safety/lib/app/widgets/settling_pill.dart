import 'dart:async';
import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

import '../theme/tokens.dart';

/// Where a [SettlingPill] sits, which decides how it looks.
enum PillPlacement {
  /// In a top bar. The words sit in a slim tint; once settled, the tint is gone and a plain icon is left,
  /// sized and placed like the bar's other icons.
  bar,

  /// Inside a line of text (a card's caption). Small, and it keeps a small tinted circle once settled, so
  /// the icon still reads as a tag beside the words.
  inline,
}

/// A status that says what it means, then gets out of the way: when it appears (or its words change) it
/// shows its icon and words for [hold], then the words slide away and it rests as its icon, still. The
/// words stay in the tooltip and for screen readers; tapping runs [onTap].
///
/// Used for the app's network status in every top bar, for a chat going to members nearby, and for where
/// the safety score came from; fits any lasting state the user should notice once but not stare at.
class SettlingPill extends StatefulWidget {
  const SettlingPill({
    super.key,
    required this.icon,
    required this.label,
    required this.color,
    required this.semanticLabel,
    this.placement = PillPlacement.bar,
    this.tooltip,
    this.onTap,
    this.pulse = false,
    this.settled = false,
    this.hold = const Duration(seconds: 3),
  });

  final IconData icon;
  final String label;
  final Color color;

  /// What a screen reader says (the state and what a tap does).
  final String semanticLabel;
  final PillPlacement placement;
  final String? tooltip;
  final VoidCallback? onTap;

  /// Soft rings from the icon while the words show, kept inside the pill: something is reaching out.
  final bool pulse;

  /// Start as just the icon: the state was already announced, or there is no room for the words.
  final bool settled;

  /// How long the words stay.
  final Duration hold;

  @override
  State<SettlingPill> createState() => _SettlingPillState();
}

class _SettlingPillState extends State<SettlingPill>
    with TickerProviderStateMixin {
  late final AnimationController _open = AnimationController(
    vsync: this,
    duration: AppMotion.long,
    value: widget.settled ? 0 : 1,
  );
  late final AnimationController _rings = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );
  Timer? _settle;
  bool _started = false;

  bool get _still => MediaQuery.disableAnimationsOf(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      if (!widget.settled) _announce();
    }
  }

  @override
  void didUpdateWidget(SettlingPill old) {
    super.didUpdateWidget(old);
    if (old.label != widget.label || old.icon != widget.icon) {
      if (!widget.settled) _announce();
    } else if (widget.settled && !old.settled) {
      _settleNow();
    }
  }

  void _announce() {
    _settle?.cancel();
    if (_still) {
      _open.value = 1;
    } else {
      _open.forward();
      if (widget.pulse) _rings.repeat();
    }
    _settle = Timer(widget.hold, _settleNow);
  }

  void _settleNow() {
    _settle?.cancel();
    if (!mounted) return;
    if (_rings.isAnimating) {
      // Let the ring in flight fade out rather than vanish.
      _rings.animateTo(1).whenCompleteOrCancel(() {
        if (mounted) _rings.value = 0;
      });
    }
    if (_still) {
      _open.value = 0;
    } else {
      _open.animateBack(0, curve: AppMotion.standard);
    }
  }

  @override
  void dispose() {
    _settle?.cancel();
    _open.dispose();
    _rings.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color;
    final inline = widget.placement == PillPlacement.inline;
    final text = Theme.of(context).textTheme;
    final style = (inline ? text.labelSmall : text.labelMedium)?.copyWith(
      color: color,
      fontWeight: inline ? FontWeight.w600 : FontWeight.w700,
      height: 1.2,
    );
    final pill = AnimatedBuilder(
      animation: Listenable.merge([_open, _rings]),
      builder: (context, _) {
        final open = AppMotion.standard.transform(_open.value);
        final words = const Interval(0.35, 1).transform(open);
        final ring = Curves.easeOut.transform(_rings.value);
        // In a bar the settled icon grows to the bar's icon scale; inline it stays small.
        final iconSize = inline ? 12.0 : lerpDouble(20, 16, open)!;
        final fill = inline ? 0.08 + 0.04 * open : 0.12 * open;
        final padding = inline
            ? EdgeInsets.lerp(
                const EdgeInsets.all(AppSpacing.xs),
                const EdgeInsets.fromLTRB(
                  AppSpacing.sm - 2,
                  3,
                  AppSpacing.sm,
                  3,
                ),
                open,
              )!
            : EdgeInsets.lerp(
                EdgeInsets.zero,
                const EdgeInsets.fromLTRB(
                  AppSpacing.sm,
                  AppSpacing.xs,
                  AppSpacing.sm + 2,
                  AppSpacing.xs,
                ),
                open,
              )!;
        // Clipped to its own outline: the rings never spill into the bar around it.
        return ClipRRect(
          borderRadius: AppRadii.pillAll,
          child: ColoredBox(
            color: fill > 0.001
                ? color.withValues(alpha: fill)
                : Colors.transparent,
            child: Padding(
              padding: padding,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox.square(
                    dimension: iconSize,
                    child: Stack(
                      alignment: Alignment.center,
                      clipBehavior: Clip.none,
                      children: [
                        if (_rings.value > 0)
                          Transform.scale(
                            scale: 0.5 + 1.1 * ring,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: color.withValues(
                                  alpha: 0.28 * (1 - ring),
                                ),
                              ),
                              child: const SizedBox.expand(),
                            ),
                          ),
                        Icon(widget.icon, size: iconSize, color: color),
                      ],
                    ),
                  ),
                  ClipRect(
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      widthFactor: open,
                      // Without it the words would stretch to the height of whatever holds the pill.
                      heightFactor: 1,
                      child: Opacity(
                        opacity: words,
                        child: Padding(
                          padding: EdgeInsetsDirectional.only(
                            start: inline ? AppSpacing.xs : AppSpacing.xs + 2,
                          ),
                          child: Text(
                            widget.label,
                            maxLines: 1,
                            softWrap: false,
                            style: style,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    return Semantics(
      button: widget.onTap != null,
      liveRegion: true,
      label: widget.semanticLabel,
      excludeSemantics: true,
      child: Tooltip(
        message: widget.tooltip ?? widget.semanticLabel,
        child: widget.onTap == null
            ? RepaintBoundary(child: pill)
            : InkWell(
                customBorder: const StadiumBorder(),
                onTap: widget.onTap,
                child: ConstrainedBox(
                  // A bar icon's touch target, without growing what is drawn.
                  constraints: const BoxConstraints(
                    minWidth: 40,
                    minHeight: 40,
                  ),
                  child: Center(
                    widthFactor: 1,
                    heightFactor: 1,
                    child: RepaintBoundary(child: pill),
                  ),
                ),
              ),
      ),
    );
  }
}
