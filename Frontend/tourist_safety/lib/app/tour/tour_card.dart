import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/ui/flush_icon.dart';
import '../theme/tokens.dart';
import 'tour.dart';

/// What the tour says about the item in the light, how far along it is, and the ways on, back and out.
class TourCard extends StatelessWidget {
  const TourCard({
    super.key,
    required this.chapters,
    required this.chapter,
    required this.stop,
    required this.first,
    required this.last,
    required this.onNext,
    required this.onBack,
    required this.onSkip,
    this.tried = false,
  });

  final List<TourChapter> chapters;
  final TourChapter chapter;
  final TourStop stop;
  final bool first;
  final bool last;

  /// The swipe that was asked for just worked.
  final bool tried;
  final VoidCallback onNext;
  final VoidCallback onBack;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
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
        child: SingleChildScrollView(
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
                  if (last)
                    const SizedBox(height: 40)
                  else
                    TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: scheme.onSurfaceVariant,
                        minimumSize: const Size(48, 40),
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: onSkip,
                      child: const Text('Skip'),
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
              ],
              const SizedBox(height: AppSpacing.md),
              Row(
                children: [
                  Expanded(
                    child: _Progress(chapters: chapters, chapter: chapter, stop: stop),
                  ),
                  if (!first)
                    IconButton(tooltip: 'Back', onPressed: onBack, icon: const Icon(Iconsax.arrow_left_2, size: 20)),
                  const SizedBox(width: AppSpacing.xs),
                  FilledButton(
                    style: FilledButton.styleFrom(minimumSize: const Size(92, 44)),
                    onPressed: tried ? null : onNext,
                    child: Text(last ? 'Done' : 'Next'),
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
                  widthFactor: i < here ? 1 : (i > here ? 0 : (c.stops.indexOf(stop) + 1) / c.stops.length),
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

/// The name of the tab that is coming up, in the middle of the shade.
class TourChapterTitle extends StatelessWidget {
  const TourChapterTitle({super.key, required this.chapter});

  final TourChapter chapter;

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 72,
          height: 72,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.white.withValues(alpha: 0.14),
            border: Border.all(color: Colors.white.withValues(alpha: 0.3)),
          ),
          child: Icon(chapter.icon, color: Colors.white, size: 30),
        ),
        const SizedBox(height: AppSpacing.md),
        Text(
          chapter.title,
          style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700),
        ),
      ],
    ),
  );
}
