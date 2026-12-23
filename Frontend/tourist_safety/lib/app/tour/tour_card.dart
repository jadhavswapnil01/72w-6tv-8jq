import 'dart:async';
import 'dart:math' as math;

import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/ui/flush_icon.dart';
import '../../core/ui/loading_mark.dart';
import '../theme/tokens.dart';
import 'tour.dart';

/// What the tour says about the item in the light, how far along it is, and the ways on, back and out.
class TourCard extends StatelessWidget {
  const TourCard({
    super.key,
    required this.chapters,
    required this.chapter,
    required this.stop,
    required this.time,
    required this.first,
    required this.last,
    required this.onNext,
    required this.onBack,
    required this.onSkip,
    this.tip = false,
    this.tried = false,
    this.folded = false,
  });

  final List<TourChapter> chapters;
  final TourChapter chapter;
  final TourStop stop;

  /// How much of the stop's time has passed.
  final Animation<double> time;
  final bool first;
  final bool last;

  /// One thing by itself: nothing before it, nothing after it.
  final bool tip;

  /// They just did what the tip is about.
  final bool tried;

  /// The item is open and has the screen: only how to close it, and the way on.
  final bool folded;
  final VoidCallback onNext;
  final VoidCallback onBack;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final duration = MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.medium;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Material(
        color: scheme.surface,
        elevation: 8,
        shadowColor: Colors.black54,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.xlAll,
          side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.6)),
        ),
        clipBehavior: Clip.antiAlias,
        child: AnimatedSize(
          duration: duration,
          curve: AppMotion.standard,
          alignment: Alignment.bottomCenter,
          child: AnimatedSwitcher(
            duration: duration,
            // The one that goes gives no size any more: the card has the size of what comes.
            layoutBuilder: (current, previous) => Stack(
              children: [
                for (final p in previous) Positioned(left: 0, right: 0, bottom: 0, child: p),
                ?current,
              ],
            ),
            child: folded ? _closing(context) : _whole(context),
          ),
        ),
      ),
    );
  }

  Widget _closing(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      key: const ValueKey('closing'),
      padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm + 2, AppSpacing.sm + 2, AppSpacing.sm + 2),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.12), shape: BoxShape.circle),
            child: Icon(Iconsax.arrow_up_2, size: 18, color: scheme.primary),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Text(
              'Tap the card again to close it',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600, height: 1.3),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          _OnButton(label: last ? 'Done' : 'Next', time: time, onPressed: onNext),
        ],
      ),
    );
  }

  Widget _whole(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return SingleChildScrollView(
      key: const ValueKey('whole'),
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.md, AppSpacing.md),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(chapter.icon, size: 16, color: scheme.primary),
              const SizedBox(width: AppSpacing.sm - 2),
              Text(
                chapter.title,
                style: text.labelMedium?.copyWith(color: scheme.primary, fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              if (last && !tip)
                const SizedBox(height: 40)
              else
                TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: scheme.onSurfaceVariant,
                    minimumSize: const Size(48, 40),
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: onSkip,
                  child: Text(tip ? 'No more tips' : 'Skip'),
                ),
            ],
          ),
          if (tried)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
              child: Row(
                children: [
                  FlushIcon(Iconsax.tick_circle5, size: 26, color: scheme.primary),
                  const SizedBox(width: AppSpacing.sm),
                  Text('That is it', style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                ],
              ),
            )
          else ...[
            Text(
              stop.title,
              style: text.titleMedium?.copyWith(fontSize: 18, fontWeight: FontWeight.w700, height: 1.25),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(stop.text, style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant, height: 1.4)),
            for (final (icon, words) in stop.points)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.sm),
                child: Row(
                  children: [
                    Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        color: scheme.primary.withValues(alpha: 0.12),
                        borderRadius: AppRadii.smAll,
                      ),
                      child: Icon(icon, size: 17, color: scheme.primary),
                    ),
                    const SizedBox(width: AppSpacing.sm + 2),
                    Expanded(
                      child: Text(words, style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600, height: 1.3)),
                    ),
                  ],
                ),
              ),
          ],
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Expanded(
                child: tip ? const SizedBox() : _Progress(chapters: chapters, chapter: chapter, stop: stop),
              ),
              if (!first)
                IconButton(tooltip: 'Back', onPressed: onBack, icon: const Icon(Iconsax.arrow_left_2, size: 20)),
              const SizedBox(width: AppSpacing.xs),
              _OnButton(label: tip ? 'Got it' : (last ? 'Done' : 'Next'), time: time, onPressed: tried ? null : onNext),
            ],
          ),
        ],
      ),
    );
  }
}

/// The way on. It fills up while the stop's time passes, and at the end it goes down as if pressed.
class _OnButton extends StatelessWidget {
  const _OnButton({required this.label, required this.time, required this.onPressed});

  final String label;
  final Animation<double> time;
  final VoidCallback? onPressed;

  /// The last part of the time, in which the button goes down.
  static const _press = 0.975;

  @override
  Widget build(BuildContext context) {
    final fill = Theme.of(context).colorScheme.onPrimary.withValues(alpha: 0.26);
    return AnimatedBuilder(
      animation: time,
      builder: (context, button) => Transform.scale(
        scale: 1 - 0.08 * math.sin(math.pi / 2 * ((time.value - _press) / (1 - _press)).clamp(0.0, 1.0)),
        child: button,
      ),
      child: FilledButton(
        style: FilledButton.styleFrom(
          minimumSize: const Size(92, 44),
          backgroundBuilder: (context, states, child) => Stack(
            fit: StackFit.passthrough,
            children: [
              if (onPressed != null)
                Positioned.fill(
                  child: AnimatedBuilder(
                    animation: time,
                    builder: (context, fill) => FractionallySizedBox(
                      alignment: AlignmentDirectional.centerStart,
                      widthFactor: time.value,
                      child: fill,
                    ),
                    child: ColoredBox(color: fill),
                  ),
                ),
              ?child,
            ],
          ),
        ),
        onPressed: onPressed,
        child: Text(label),
      ),
    );
  }
}

/// One bar for each tab, filled as far as its stops are seen.
class _Progress extends StatelessWidget {
  const _Progress({required this.chapters, required this.chapter, required this.stop});

  final List<TourChapter> chapters;
  final TourChapter chapter;
  final TourStop stop;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    final here = chapters.indexOf(chapter);
    return Semantics(
      label: '${chapter.title}, part ${here + 1} of ${chapters.length}',
      child: Row(
        children: [
          for (final (i, c) in chapters.indexed)
            Flexible(
              child: Container(
                height: 5,
                constraints: const BoxConstraints(maxWidth: 40),
                margin: const EdgeInsets.only(right: 5),
                decoration: BoxDecoration(color: color.withValues(alpha: 0.18), borderRadius: AppRadii.pillAll),
                alignment: AlignmentDirectional.centerStart,
                child: AnimatedFractionallySizedBox(
                  duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.long,
                  curve: AppMotion.standard,
                  alignment: AlignmentDirectional.centerStart,
                  heightFactor: 1,
                  widthFactor: i < here || stop == c.empty
                      ? 1
                      : (i > here ? 0 : (c.stops.indexOf(stop) + 1) / c.stops.length),
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: color, borderRadius: AppRadii.pillAll),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The name of the tab that is coming up, in the middle of the shade. When it takes a while, what is being done.
class TourChapterTitle extends StatefulWidget {
  const TourChapterTitle({super.key, required this.chapter});

  final TourChapter chapter;

  @override
  State<TourChapterTitle> createState() => _TourChapterTitleState();
}

class _TourChapterTitleState extends State<TourChapterTitle> {
  bool _busy = false;
  late final Timer _soon = Timer(const Duration(milliseconds: 500), () => setState(() => _busy = true));

  @override
  void initState() {
    super.initState();
    _soon;
  }

  @override
  void dispose() {
    _soon.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Center(
    child: LoadingMark(
      icon: widget.chapter.icon,
      title: widget.chapter.title,
      words: widget.chapter.loading,
      busy: _busy,
      onDark: true,
    ),
  );
}
