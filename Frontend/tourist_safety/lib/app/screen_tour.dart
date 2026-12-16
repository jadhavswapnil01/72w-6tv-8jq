import 'dart:async';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import '../services/tour_service.dart';
import 'prompt_coordinator.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutorial_coach_mark/tutorial_coach_mark.dart';

import 'theme/tokens.dart';

/// One step of a screen's guided tour: the widget it points at and what it says.
///
/// The target only needs the key (`KeyedSubtree(key: step.target, child: ...)`); the words live
/// with the tour, not in the widget tree.
class TourStep {
  const TourStep(
    this.target, {
    required this.title,
    required this.body,
    this.circle = false,
    this.illustration,
  });

  final GlobalKey target;
  final String title;
  final String body;

  /// Drawn above the title, for things easier shown than said (a swipe).
  final Widget? illustration;

  /// Highlight with a circle (round buttons) instead of a rounded rectangle.
  final bool circle;
}

/// A screen's guided tour (tutorial_coach_mark), in the app's own step card.
///
/// Steps without a target on screen are left out; a step below the fold is scrolled into view
/// before it is shown; leaving the screen mid-tour takes the tour down.
mixin ScreenTour<T extends StatefulWidget> on State<T> {
  /// Where a revealed target lands in its scroll view (0 = top, 1 = bottom).
  static const double _revealAt = 0.3;

  TutorialCoachMark? _coach;

  bool get tourShowing => _coach != null;

  /// Takes a tour that is up down at once (what it points at has gone: the user moved on).
  void dismissTour() {
    final coach = _coach;
    if (coach == null) return;
    coach.removeOverlayEntry();
    _ended(coach);
  }

  /// The tour ended: every step shown, skipped, or the screen closed.
  void onTourEnded() {}

  /// Marked seen once the tour is really on screen ([startTour]'s seenKey).
  String? _seenKey;

  /// The prompt that asked for it: forgotten again when the tour could not show, so the next visit retries.
  String? _promptId;

  /// Shows the [steps] that are on screen, in order. False when none is, and nothing shows.
  /// [seenKey] is marked seen only when the tour actually appears; when it cannot (the user left the
  /// screen first), [promptId] is released so the tour is asked for again on the next visit.
  bool startTour(List<TourStep> steps, {String? seenKey, String? promptId}) {
    if (!mounted) return false;
    final shown = [
      for (final s in steps)
        if (_laidOut(s.target)) s,
    ];
    if (shown.isEmpty) return false;
    _coach?.removeOverlayEntry(); // a tour already up gives way
    final coach = _build(shown);
    _coach = coach;
    _steps = shown;
    _seenKey = seenKey;
    _promptId = promptId;
    _showWhenStill(coach, shown.first.target);
    return true;
  }

  List<TourStep> _steps = const [];

  /// Where [key]'s widget really is on screen: through every transform on the way (a title scaled down
  /// to fit its bar, a section sliding in). The coach mark's own measure takes the unscaled size.
  static Rect? _visibleRect(GlobalKey key) {
    final box = key.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);
  }

  /// A target outside any scroll view is pinned to the rectangle measured once it is still; one in a
  /// scroll view keeps its key, so it is measured again after it is scrolled into view.
  TargetFocus _focus(TourStep step, int i, int count, {bool measured = false}) {
    final rect = measured && Scrollable.maybeOf(step.target.currentContext!) == null ? _visibleRect(step.target) : null;
    return TargetFocus(
      identify: i,
      keyTarget: rect == null ? step.target : null,
      targetPosition: rect == null ? null : TargetPosition(rect.size, rect.topLeft),
      shape: step.circle ? ShapeLightFocus.Circle : ShapeLightFocus.RRect,
      radius: AppRadii.lg,
      contents: [
        TargetContent(
          align: _contentAlignFor(step.target),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.md),
          builder: (context, controller) => _TourCard(step: step, index: i, count: count, controller: controller),
        ),
      ],
    );
  }

  TutorialCoachMark _build(List<TourStep> shown, {bool measured = false}) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    late final TutorialCoachMark coach;
    coach = TutorialCoachMark(
      targets: [for (var i = 0; i < shown.length; i++) _focus(shown[i], i, shown.length, measured: measured)],
      hideSkip: true, // the card has its own
      pulseEnable: false,
      colorShadow: Colors.black,
      opacityShadow: 0.72,
      paddingFocus: AppSpacing.sm,
      focusAnimationDuration: reduceMotion ? Duration.zero : AppMotion.long,
      unFocusAnimationDuration: reduceMotion ? Duration.zero : AppMotion.medium,
      beforeFocus: (target) async {
        final key = target.keyTarget;
        if (key != null) await _reveal(key, reduceMotion);
      },
      onFinish: () => _ended(coach),
      onSkip: () {
        _ended(coach);
        return true;
      },
    );
    return coach;
  }

  /// Waits until [key]'s widget has stopped moving and sits wholly on screen on the top route (a tab
  /// that has finished sliding in, a section that has faded in). False when the user moved on first.
  Future<bool> settledOnScreen(GlobalKey key, {int maxFrames = 120}) async {
    Rect? last;
    var still = 0;
    for (var i = 0; i < maxFrames && still < 4; i++) {
      await SchedulerBinding.instance.endOfFrame;
      if (!mounted) return false;
      final r = _visibleRect(key);
      if (r == null) {
        still = 0;
        continue;
      }
      final same = last != null && (r.topLeft - last.topLeft).distance < 0.5 && r.size == last.size;
      still = same ? still + 1 : 0;
      last = r;
    }
    final r = _visibleRect(key);
    return mounted && still >= 4 && r != null && _onScreen(r);
  }

  /// The tour could not be shown: nothing is marked seen, and the queue is released at once.
  void _abandon(TutorialCoachMark coach) {
    if (!identical(_coach, coach)) return;
    final id = _promptId;
    if (id != null) PromptCoordinator.instance.forget((p) => p == id);
    _ended(coach);
  }

  /// On screen means: its first target sits inside the screen (a tab that is not showing is moved aside
  /// or covered) and its route is the top one.
  bool _onScreen(Rect r) {
    final size = MediaQuery.sizeOf(context);
    // Wholly inside the screen sideways: a tab still sliding in is not "there" yet.
    return r.left >= -1 &&
        r.right <= size.width + 1 &&
        r.center.dy >= 0 &&
        r.center.dy <= size.height &&
        (ModalRoute.of(context)?.isCurrent ?? true) &&
        TickerMode.valuesOf(context).enabled;
  }

  /// Shows the tour once its first target has stopped moving (a tab sliding in, a list animating in,
  /// a bar settling): the spotlight is measured once, so a target still in motion would be missed.
  Future<void> _showWhenStill(TutorialCoachMark coach, GlobalKey first) async {
    Rect? last;
    var still = 0;
    for (var i = 0; i < 90 && still < 3; i++) {
      await SchedulerBinding.instance.endOfFrame;
      if (!mounted) return;
      if (!identical(_coach, coach)) return;
      final r = _visibleRect(first);
      if (r == null) {
        still = 0;
        continue;
      }
      final same =
          last != null &&
          (r.topLeft - last.topLeft).distance < 0.5 &&
          r.size == last.size;
      still = same ? still + 1 : 0;
      last = r;
    }
    if (!mounted || !identical(_coach, coach)) return;
    final rect = _visibleRect(first);
    if (rect == null || !_onScreen(rect) || !_steps.every((s) => _laidOut(s.target))) {
      _abandon(
        coach,
      ); // the user moved on before it could show: try again next visit
      return;
    }
    // Measured now that everything is still, through any scaling on the way.
    final ready = _build(_steps, measured: true);
    _coach = ready;
    final key = _seenKey;
    if (key != null) unawaited(TourService().markSeen(key));
    ready.show(context: context, rootOverlay: true);
  }

  void _ended(TutorialCoachMark coach) {
    if (!identical(_coach, coach)) return;
    _coach = null;
    onTourEnded();
  }

  @override
  void dispose() {
    final coach = _coach;
    if (coach != null) {
      _coach = null;
      coach.removeOverlayEntry();
      final id = _promptId;
      if (id != null) PromptCoordinator.instance.forget((p) => p == id);
      onTourEnded();
    }
    super.dispose();
  }

  static bool _laidOut(GlobalKey key) {
    final box = key.currentContext?.findRenderObject();
    return box is RenderBox && box.attached && box.hasSize;
  }

  static Rect _globalRect(RenderBox box) =>
      box.localToGlobal(Offset.zero) & box.size;

  /// The part of the screen a target must sit in to count as visible: inside its scroll view,
  /// and clear of the system bars and the app's floating bars.
  bool _fullyVisible(BuildContext target) {
    final box = target.findRenderObject() as RenderBox;
    final scrollable = Scrollable.maybeOf(target);
    if (scrollable == null) return true; // nothing to scroll
    final media = MediaQuery.of(context);
    final screen = Offset.zero & media.size;
    final clear = Rect.fromLTRB(
      screen.left,
      screen.top + media.padding.top + AppBars.topHeight,
      screen.right,
      screen.bottom - media.padding.bottom - AppBars.bottomHeight,
    );
    final viewport = _globalRect(
      scrollable.context.findRenderObject() as RenderBox,
    ).intersect(clear);
    final rect = _globalRect(box);
    return rect.top >= viewport.top && rect.bottom <= viewport.bottom;
  }

  Future<void> _reveal(GlobalKey key, bool reduceMotion) async {
    final target = key.currentContext;
    if (target == null || !target.mounted || _fullyVisible(target)) return;
    await Scrollable.ensureVisible(
      target,
      alignment: _revealAt,
      duration: reduceMotion ? Duration.zero : AppMotion.long,
      curve: AppMotion.standard,
    );
  }

  /// The card goes on the roomier side of where the target will be once it is revealed.
  ContentAlign _contentAlignFor(GlobalKey key) {
    final target = key.currentContext!;
    final box = target.findRenderObject() as RenderBox;
    var rect = _globalRect(box);
    final scrollable = Scrollable.maybeOf(target);
    if (scrollable != null &&
        axisDirectionToAxis(scrollable.axisDirection) == Axis.vertical &&
        !_fullyVisible(target)) {
      final viewport = RenderAbstractViewport.maybeOf(box);
      final position = scrollable.position;
      if (viewport != null) {
        final to = viewport
            .getOffsetToReveal(box, _revealAt)
            .offset
            .clamp(position.minScrollExtent, position.maxScrollExtent);
        rect = rect.shift(Offset(0, position.pixels - to));
      }
    }
    return rect.center.dy > MediaQuery.sizeOf(context).height * 0.55
        ? ContentAlign.top
        : ContentAlign.bottom;
  }
}

class _TourCard extends StatelessWidget {
  const _TourCard({
    required this.step,
    required this.index,
    required this.count,
    required this.controller,
  });

  final TourStep step;
  final int index;
  final int count;
  final TutorialCoachMarkController controller;

  bool get _last => index == count - 1;

  void _act(VoidCallback action) {
    HapticFeedback.selectionClick();
    action();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: reduceMotion ? Duration.zero : AppMotion.medium,
          curve: AppMotion.enter,
          builder: (context, t, child) => Opacity(
            opacity: t,
            child: Transform.translate(
              offset: Offset(0, (1 - t) * AppSpacing.md),
              child: child,
            ),
          ),
          child: Material(
            color: scheme.surface,
            elevation: 8,
            shadowColor: Colors.black54,
            shape: RoundedRectangleBorder(
              borderRadius: AppRadii.xlAll,
              side: BorderSide(
                color: scheme.outlineVariant.withValues(alpha: 0.7),
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Where you are in the tour, and the way out of it.
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg + 4,
                    AppSpacing.sm,
                    AppSpacing.xs,
                    0,
                  ),
                  child: Row(
                    children: [
                      Semantics(
                        label: 'Step ${index + 1} of $count',
                        excludeSemantics: true,
                        child: _Progress(
                          index: index,
                          count: count,
                          still: reduceMotion,
                        ),
                      ),
                      const Spacer(),
                      if (!_last)
                        TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: scheme.onSurfaceVariant,
                            visualDensity: VisualDensity.compact,
                            minimumSize: const Size(48, 40),
                          ),
                          onPressed: () => _act(controller.skip),
                          child: const Text('Skip'),
                        )
                      else
                        const SizedBox(height: 40),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg + 4,
                    AppSpacing.xs,
                    AppSpacing.lg + 4,
                    0,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (step.illustration != null) ...[
                        Center(child: step.illustration!),
                        const SizedBox(height: AppSpacing.sm),
                      ],
                      Text(
                        step.title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: scheme.onSurface,
                          height: 1.25,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs + 2),
                      Text(
                        step.body,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                          height: 1.45,
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.sm,
                    AppSpacing.md,
                    AppSpacing.md,
                    AppSpacing.md,
                  ),
                  child: Row(
                    children: [
                      if (index > 0)
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            minimumSize: const Size(48, 44),
                          ),
                          onPressed: () => _act(controller.previous),
                          icon: const Icon(Icons.arrow_back_rounded, size: 18),
                          label: const Text('Back'),
                        ),
                      const Spacer(),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(96, 44),
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.lg + 2,
                            vertical: AppSpacing.sm,
                          ),
                        ),
                        onPressed: () => _act(controller.next),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(_last ? 'Got it' : 'Next'),
                            const SizedBox(width: AppSpacing.xs + 2),
                            Icon(
                              _last
                                  ? Icons.check_rounded
                                  : Icons.arrow_forward_rounded,
                              size: 18,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The tour's steps as dots, the current one drawn out long; steps already seen stay coloured.
class _Progress extends StatelessWidget {
  const _Progress({
    required this.index,
    required this.count,
    required this.still,
  });

  final int index;
  final int count;
  final bool still;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < count; i++)
          AnimatedContainer(
            duration: still ? Duration.zero : AppMotion.medium,
            curve: AppMotion.standard,
            width: i == index ? 20 : 6,
            height: 6,
            margin: const EdgeInsets.only(right: 4),
            decoration: BoxDecoration(
              color: i <= index ? primary : primary.withValues(alpha: 0.22),
              borderRadius: AppRadii.pillAll,
            ),
          ),
      ],
    );
  }
}

/// A finger sliding left and back over a track: "swipe sideways" without words.
class SwipeIllustration extends StatefulWidget {
  const SwipeIllustration({super.key});

  @override
  State<SwipeIllustration> createState() => _SwipeIllustrationState();
}

class _SwipeIllustrationState extends State<SwipeIllustration>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _c
        ..stop()
        ..value = 0.25;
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
    final scheme = Theme.of(context).colorScheme;
    const width = 168.0;
    return ExcludeSemantics(
      child: SizedBox(
        width: width,
        height: 56,
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            // 0-0.45 slide left, 0.5-0.95 slide back right; a short rest at each end.
            final t = _c.value;
            final leftward = t < 0.5;
            final p = Curves.easeInOutCubic.transform(
              ((leftward ? t : t - 0.5) / 0.45).clamp(0.0, 1.0),
            );
            final x = leftward ? 1 - p : p; // 1 = right end, 0 = left end
            final fingerX = 20 + x * (width - 64);
            return Stack(
              clipBehavior: Clip.none,
              children: [
                // The track, with the stretch just travelled lit up.
                Positioned(
                  left: 16,
                  right: 16,
                  top: 18,
                  height: 6,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHighest,
                      borderRadius: AppRadii.pillAll,
                    ),
                  ),
                ),
                Positioned(
                  left: 16 + (leftward ? fingerX - 4 : 0),
                  width: leftward ? (width - 32) - (fingerX - 4) : fingerX + 4,
                  top: 18,
                  height: 6,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.55),
                      borderRadius: AppRadii.pillAll,
                    ),
                  ),
                ),
                Positioned(
                  left: fingerX,
                  top: 8,
                  child: Icon(
                    Icons.touch_app_rounded,
                    size: 36,
                    color: scheme.primary,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
