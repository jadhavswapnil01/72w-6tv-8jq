// lib/features/flex/make_card.dart
//
// What Saarthi understood of "make me a story of today, no faces", under its answer: what it will show, and how long they can wait.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../core/ui/motion.dart';
import '../../utils/app_colors.dart';
import 'flex_doors.dart';
import 'maker.dart';
import 'making.dart';
import 'telling.dart';
import 'wish.dart';

class MakeMediaCard extends StatelessWidget {
  const MakeMediaCard({super.key, required this.card});

  final Map<String, Object?> card;

  @override
  Widget build(BuildContext context) {
    final w = Wish.of(card), marks = w.marks;
    final places = w.places == 1 && w.names.length == 1 ? null : '${w.places} place${w.places == 1 ? '' : 's'}';
    final line = [
      switch (w.kind) {
        'film' => 'Film',
        'post' => 'Post',
        'book' => 'Trip book',
        _ => 'Story',
      },
      if (w.places > 0) ?places,
      if (w.when.isNotEmpty && w.when != w.label) w.when,
    ].join('  ·  ');
    return Container(
      width: double.infinity,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadii.lgAll,
        border: Border.all(color: AppColors.border),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  ExcludeSemantics(
                    child: w.kind == 'book'
                        ? BookSmall(Telling(title: w.title ?? w.label, halts: [for (final n in w.names) Halt(n)]))
                        : FlexFan(
                            Telling(title: w.title ?? w.label, words: w.words ?? '', halts: [for (final n in w.names) Halt(n)]),
                            style: w.style,
                            look: w.lookOf,
                          ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          w.label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 16, height: 1.25, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          line,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12.5, height: 1.35, color: AppColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (marks.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.md),
                Wrap(spacing: 6, runSpacing: 6, children: [for (final (icon, text) in marks) _Mark(icon, text)]),
              ],
              const SizedBox(height: AppSpacing.md),
              ListenableBuilder(
                listenable: Making.instance,
                builder: (context, _) => AnimatedSize(
                  duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.medium,
                  curve: AppMotion.standard,
                  alignment: Alignment.topCenter,
                  child: _foot(context, w),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static void _go(BuildContext context, Wish w) {
    unawaited(HapticFeedback.selectionClick());
    unawaited(context.push(w.kind == 'book' ? Routes.flexBook : Routes.flex, extra: w));
  }

  Widget _foot(BuildContext context, Wish w) {
    if (w.kind == 'book') {
      // It opens at once and gets its photos while they turn the pages.
      return FilledButton.icon(
        onPressed: () => _go(context, w),
        style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 46)),
        icon: const Icon(Iconsax.book_1, size: 19),
        label: const Text('Open the book'),
      );
    }
    final made = Making.instance, m = made.about(w) ? made.maker : null;
    if (m != null && m.stage != MakerStage.asking) {
      return m.working
          ? _Running(m: m, onTap: () => _go(context, made.wish!))
          : FilledButton.icon(
              onPressed: () => _go(context, made.wish!),
              style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 46)),
              icon: const Icon(Iconsax.tick_circle, size: 19),
              label: const Text('Ready: open it'),
            );
    }
    if (w.pace case final p?) {
      return FilledButton.icon(
        onPressed: () => _go(context, w),
        style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 46)),
        icon: Icon(p.icon, size: 19),
        label: Text('Make it', semanticsLabel: 'Make it, ${p.line}'),
      );
    }
    // How long can they wait? One tap answers and starts.
    final large = MediaQuery.textScalerOf(context).scale(1) > 1.25;
    final all = [for (final p in Pace.values) _PaceTile(p, wide: large, onTap: () => _go(context, w.at(p)))];
    return large
        ? Column(
            children: [
              for (final (i, t) in all.indexed) ...[if (i > 0) const SizedBox(height: 6), t],
            ],
          )
        : IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, t) in all.indexed) ...[if (i > 0) const SizedBox(width: 6), Expanded(child: t)],
              ],
            ),
          );
  }
}

class _Mark extends StatelessWidget {
  const _Mark(this.icon, this.text);

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
    decoration: BoxDecoration(color: AppColors.primary.withValues(alpha: 0.10), borderRadius: AppRadii.pillAll),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: AppColors.primary),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
          ),
        ),
      ],
    ),
  );
}

class _PaceTile extends StatelessWidget {
  const _PaceTile(this.pace, {required this.wide, required this.onTap});

  final Pace pace;
  final bool wide;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final icon = Icon(pace.icon, size: 21, color: AppColors.primary);
    final words = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: wide ? CrossAxisAlignment.start : CrossAxisAlignment.center,
      children: [
        Text(
          pace.label,
          textAlign: wide ? null : TextAlign.center,
          style: TextStyle(fontSize: 13.5, height: 1.25, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
        ),
        const SizedBox(height: 2),
        Text(
          pace.line,
          textAlign: wide ? null : TextAlign.center,
          style: TextStyle(fontSize: 11.5, height: 1.3, color: AppColors.textSecondary),
        ),
      ],
    );
    return Semantics(
      button: true,
      child: PressScale(
        child: Material(
          color: AppColors.primary.withValues(alpha: 0.07),
          shape: RoundedRectangleBorder(
            borderRadius: AppRadii.mdAll,
            side: BorderSide(color: AppColors.primary.withValues(alpha: 0.22)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 10),
              child: wide
                  ? Row(
                      children: [
                        const SizedBox(width: 4),
                        icon,
                        const SizedBox(width: AppSpacing.md),
                        Expanded(child: words),
                      ],
                    )
                  : Column(children: [icon, const SizedBox(height: 6), words]),
            ),
          ),
        ),
      ),
    );
  }
}

class _Running extends StatelessWidget {
  const _Running({required this.m, required this.onTap});

  final Maker m;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: AppRadii.mdAll,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(switch (m.stage) {
                  MakerStage.looking => 'Looking at your photos',
                  MakerStage.planning => 'Putting it together',
                  _ => 'Reading your photos',
                }, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
              ),
              if (m.of > 0 && m.stage != MakerStage.planning)
                Text(
                  '${m.done} of ${m.of}',
                  style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary, fontFeatures: const [FontFeature.tabularFigures()]),
                ),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right_rounded, size: 20, color: AppColors.textSecondary),
            ],
          ),
          const SizedBox(height: 7),
          ClipRRect(
            borderRadius: AppRadii.pillAll,
            child: LinearProgressIndicator(
              value: m.of == 0 || m.stage == MakerStage.planning ? null : m.done / m.of,
              minHeight: 4,
              color: AppColors.primary,
              backgroundColor: AppColors.primary.withValues(alpha: 0.14),
            ),
          ),
        ],
      ),
    ),
  );
}
