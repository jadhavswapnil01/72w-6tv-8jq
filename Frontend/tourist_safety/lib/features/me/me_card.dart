// lib/features/me/me_card.dart
//
// Where the traveller is and what comes next, in one card. A tap says how Saarthi knows, and lets them put it right.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/motion.dart';
import '../../utils/app_colors.dart';
import '../dev/dev_access.dart';
import '../map/way_on_map.dart';
import '../trips/trip_api.dart';
import '../trips/trip_plan.dart';
import 'how_sheet.dart';
import 'me_state.dart';
import 'me_store.dart';
import 'me_words.dart';

class MeCard extends StatelessWidget {
  const MeCard({super.key});

  @override
  Widget build(BuildContext context) => DevSwitch(
    MeStore.flag,
    child: ValueListenableBuilder(
      valueListenable: MeStore.instance.state,
      builder: (context, state, _) {
        final words = state == null ? null : MeWords.of(state);
        return AnimatedSize(
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.medium,
          curve: AppMotion.enter,
          alignment: Alignment.topCenter,
          child: words == null
              ? const SizedBox(width: double.infinity)
              : Padding(padding: const EdgeInsets.only(top: AppSpacing.md), child: MeView(state: state!, words: words)),
        );
      },
    ),
  );
}

class MeView extends StatefulWidget {
  const MeView({super.key, required this.state, required this.words, this.plan});

  final MeState state;
  final MeWords words;

  /// For drawings; else the saved one.
  final TripPlan? plan;

  @override
  State<MeView> createState() => _MeViewState();
}

class _MeViewState extends State<MeView> {
  late TripPlan? _plan = widget.plan;
  String? _answering;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    TripApi.instance.changed.addListener(_load);
  }

  @override
  void dispose() {
    TripApi.instance.changed.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    if (widget.plan != null) return;
    final plan = (await TripApi.instance.kept())?.plan;
    if (mounted) setState(() => _plan = plan);
  }

  TripItem? _item(String? id) => _plan?.items.where((i) => i.id == id).firstOrNull;

  Future<void> _answer(MeQuestion q, String word) async {
    if (_answering != null) return;
    unawaited(HapticFeedback.selectionClick());
    setState(() => _answering = word);
    await MeStore.instance.said(word, item: q.ask.item);
    if (mounted) setState(() => _answering = null);
  }

  void _way(MeNext next) {
    final it = _item(next.item);
    final to = it?.kind == ItemKind.travel ? it?.from : it?.place;
    WayOnMap.show(context, to?.name ?? next.name, lat: to?.lat, lng: to?.lng, googleId: to?.gplace, address: to?.address, city: to?.city);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final s = widget.state, w = widget.words, next = s.next;
    final part = s.phase == MePhase.journey && s.leg?.state == 'on' ? s.leg?.part : null;
    final question = s.ask.map((a) {
      final it = _item(a.item);
      return a.item != null && it == null ? null : MeQuestion.of(a, it == null ? null : (it.kind == ItemKind.travel ? it.label : it.place?.name));
    }).nonNulls.firstOrNull;
    final showNext = next != null && !const {MePhase.before, MePhase.over}.contains(s.phase) && next.item != s.leg?.item;
    return PressScale(
      child: Material(
        color: scheme.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.lgAll,
          side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => showHow(context, plan: _plan),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SwapFade(
                  alignment: Alignment.topLeft,
                  child: _Head(key: ValueKey('${w.kicker}${w.title}'), words: w, sure: s.sure),
                ),
                if (part != null) ...[const SizedBox(height: AppSpacing.md), WayBar(part: part, from: s.leg?.origin, to: s.leg?.to)],
                if (showNext) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
                    child: Divider(height: 1, color: scheme.outlineVariant.withValues(alpha: 0.5)),
                  ),
                  _Next(next: next, now: s.at, icon: _item(next.item)?.icon ?? Iconsax.location, onWay: () => _way(next)),
                ],
                if (question != null) ...[
                  const SizedBox(height: AppSpacing.md),
                  _Question(question: question, answering: _answering, onAnswer: (word) => _answer(question, word)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Head extends StatelessWidget {
  const _Head({super.key, required this.words, required this.sure});

  final MeWords words;
  final double sure;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      IconDisc(words.icon, size: 44, iconSize: 22),
      const SizedBox(width: AppSpacing.md),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              words.kicker,
              style: TextStyle(fontSize: 11, height: 1.3, fontWeight: FontWeight.w800, letterSpacing: 0.4, color: AppColors.primary),
            ),
            Text(
              words.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 17, height: 1.2, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
            ),
            if (words.line?.isNotEmpty ?? false)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  words.line!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                ),
              ),
          ],
        ),
      ),
      const SizedBox(width: AppSpacing.sm),
      Semantics(label: sureWords(sure), child: SegmentMeter(value: sure)),
      Icon(Iconsax.arrow_right_3, size: 16, color: AppColors.textSecondary),
    ],
  );
}

/// How much of a journey is behind them.
class WayBar extends StatelessWidget {
  const WayBar({super.key, required this.part, this.from, this.to});

  final double part;
  final String? from, to;

  @override
  Widget build(BuildContext context) {
    final names = TextStyle(fontSize: 11.5, color: AppColors.textSecondary);
    return Column(
      children: [
        TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: part.clamp(0.0, 1.0)),
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 700),
          curve: AppMotion.enter,
          builder: (context, v, _) => ClipRRect(
            borderRadius: AppRadii.pillAll,
            child: LinearProgressIndicator(
              value: v,
              minHeight: 6,
              color: AppColors.primary,
              backgroundColor: AppColors.primary.withValues(alpha: 0.14),
              semanticsLabel: 'Way behind you',
            ),
          ),
        ),
        if (from != null && to != null)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xs + 2),
            child: Row(
              children: [
                Expanded(child: Text(from!, maxLines: 1, overflow: TextOverflow.ellipsis, style: names)),
                const SizedBox(width: AppSpacing.md),
                Expanded(child: Text(to!, maxLines: 1, textAlign: TextAlign.end, overflow: TextOverflow.ellipsis, style: names)),
              ],
            ),
          ),
      ],
    );
  }
}

class _Next extends StatelessWidget {
  const _Next({required this.next, required this.now, required this.icon, required this.onWay});

  final MeNext next;
  final DateTime now;
  final IconData icon;
  final VoidCallback onWay;

  @override
  Widget build(BuildContext context) {
    final leave = next.leaveBy, start = next.start, km = next.km;
    final late = leave != null && leave.isBefore(now);
    final soon = leave != null && leave.difference(now) < const Duration(hours: 3);
    final line = [
      if (start != null) whenWords(start, now),
      if (soon) late ? 'time to go' : 'leave by ${clockWords(leave)}' else if (km != null && km >= 0.1) '${km < 10 ? km.toStringAsFixed(1) : km.round()} km',
    ].join('  ·  ');
    return Row(
      children: [
        SizedBox(width: 44, child: Icon(icon, size: 20, color: AppColors.textSecondary)),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Next: ${next.name}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
              ),
              if (line.isNotEmpty)
                Text(
                  line,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, fontWeight: late ? FontWeight.w700 : FontWeight.w400, color: late ? AppColors.warningText : AppColors.textSecondary),
                ),
            ],
          ),
        ),
        IconButton(tooltip: 'Directions', onPressed: onWay, icon: Icon(Iconsax.routing_2, size: 20, color: AppColors.primary)),
      ],
    );
  }
}

class _Question extends StatelessWidget {
  const _Question({required this.question, required this.answering, required this.onAnswer});

  final MeQuestion question;
  final String? answering;
  final ValueChanged<String> onAnswer;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.md, AppSpacing.xs),
    decoration: BoxDecoration(color: AppColors.primary.withValues(alpha: 0.08), borderRadius: AppRadii.mdAll),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          question.text,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 14, height: 1.3, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
        ),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.xs,
          children: [
            for (final (word, label) in question.answers)
              ChoiceChip(
                label: Text(label),
                selected: answering == word,
                showCheckmark: false,
                onSelected: answering == null ? (_) => onAnswer(word) : (_) {},
              ),
          ],
        ),
      ],
    ),
  );
}
