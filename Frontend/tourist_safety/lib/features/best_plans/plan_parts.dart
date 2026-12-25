// lib/features/best_plans/plan_parts.dart
//
// What the ready plans are drawn with: the pictures of a plan, its card in a list, whether a day is right for it, and the week to choose from.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/motion.dart';
import '../../core/ui/place_picture.dart';
import '../../utils/app_colors.dart';
import '../ai/assistant/chat_cards.dart' show cardIcon;
import '../guide/guide_sheets.dart' show CategoryBand;
import '../plans/day_plan.dart';
import '../trips/trip_plan.dart';
import 'best_plans.dart';

/// Up to three places of a plan as one picture. Only free pictures: a list asks Google for nothing.
class PlanPictures extends StatelessWidget {
  const PlanPictures(this.stops, {super.key, this.icon, this.onTap});

  final List<PlanPlace> stops;

  /// The sign of the plan, where no place has a picture.
  final String? icon;
  final ValueChanged<PlanPlace>? onTap;

  @override
  Widget build(BuildContext context) {
    final seen = [
      for (final s in stops)
        if (s.picture != null) s,
    ].take(3).toList();
    Widget one(PlanPlace p) => GestureDetector(
      onTap: onTap == null ? null : () => onTap!(p),
      child: PlacePicture(p.photos, free: p.picture, google: false, credit: false, meanwhile: CategoryBand(p.category)),
    );
    const gap = 2.0;
    return switch (seen) {
      [] => CategoryBand(stops.firstOrNull?.category ?? 'sight', icon: icon == null ? null : cardIcon(icon), size: 40),
      [final a] => one(a),
      [final a, final b] => Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(flex: 3, child: one(a)),
          const SizedBox(width: gap),
          Expanded(flex: 2, child: one(b)),
        ],
      ),
      [final a, final b, final c, ...] => Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(flex: 2, child: one(a)),
          const SizedBox(width: gap),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: one(b)),
                const SizedBox(height: gap),
                Expanded(child: one(c)),
              ],
            ),
          ),
        ],
      ),
    };
  }
}

(IconData, Color) _signOf(PlanVerdict v) => (
  v.icon == null ? Iconsax.tick_circle : cardIcon(v.icon),
  switch (v.verdict) {
    Verdict.good => AppColors.successText,
    Verdict.betterOn => AppColors.warningText,
    Verdict.avoid => AppColors.errorText,
  },
);

/// "Rain is likely tomorrow (80%); today is better", with its sign.
class VerdictLine extends StatelessWidget {
  const VerdictLine(this.verdict, {super.key, this.onOther, this.maxLines = 2});

  final PlanVerdict verdict;

  /// Takes the day that is better.
  final ValueChanged<DateTime>? onOther;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = _signOf(verdict);
    final other = verdict.verdict == Verdict.betterOn ? verdict.day : null;
    return Row(
      children: [
        Icon(icon, size: 17, color: color),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Text(
            verdict.text,
            maxLines: maxLines,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13, height: 1.3, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
          ),
        ),
        if (other != null && onOther != null)
          TextButton(
            style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10), visualDensity: VisualDensity.compact),
            onPressed: () => onOther!(other),
            child: Text('Take ${nearDay(other)}'),
          ),
      ],
    );
  }
}

/// "today", "tomorrow", "Sunday", "12 Jan".
String nearDay(DateTime day) => switch (daysBetween(DateTime.now(), day)) {
  0 => 'today',
  1 => 'tomorrow',
  < 7 => DateFormat('EEEE').format(day),
  _ => DateFormat('d MMM').format(day),
};

/// "9:00 am to 8:00 pm".
String? hoursOf(ReadyPlan p) {
  final a = minutesOf(p.start), b = minutesOf(p.end);
  return a == null || b == null ? null : spanOf(a, b);
}

/// A plan in a list: its places as a picture, how long it is, whether today is a day for it.
class PlanTile extends StatelessWidget {
  const PlanTile(this.plan, {super.key, this.height = 156, this.day});

  final ReadyPlan plan;

  /// The day they are in this town.
  final DateTime? day;
  final double height;

  void _open(BuildContext context) {
    HapticFeedback.selectionClick();
    unawaited(context.push(Routes.plan(plan.id, day == null ? null : wireDay(day!)), extra: plan));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final facts = ['${plan.places} places', ?hoursOf(plan), if (plan.km case final km? when km >= 1) '${km.round()} km'].join('  ·  ');
    final names = [for (final s in plan.stops) s.name].join(', ');
    return Semantics(
      button: true,
      label: '${plan.title}, $facts. ${plan.verdict?.text ?? ''}',
      excludeSemantics: true,
      child: PressScale(
        child: Material(
          color: scheme.surface,
          shape: RoundedRectangleBorder(
            borderRadius: AppRadii.lgAll,
            side: BorderSide(color: AppColors.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => _open(context),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height: height,
                  width: double.infinity,
                  child: IgnorePointer(child: PlanPictures(plan.stops, icon: plan.icon)),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.md, AppSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text(
                              plan.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 16.5, height: 1.25, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
                            ),
                          ),
                          if (plan.from case final p?) ...[const SizedBox(width: AppSpacing.md), _From(p)],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(facts, style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
                      const SizedBox(height: AppSpacing.sm),
                      Text(
                        names,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, color: AppColors.textPrimary),
                      ),
                      if (plan.verdict case final v?) ...[const SizedBox(height: AppSpacing.sm), VerdictLine(v)],
                      if (plan.why case final w?) ...[
                        const SizedBox(height: AppSpacing.xs + 2),
                        Row(
                          children: [
                            Icon(Iconsax.heart, size: 16, color: AppColors.primary),
                            const SizedBox(width: AppSpacing.sm + 1),
                            Expanded(
                              child: Text(
                                w,
                                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                              ),
                            ),
                          ],
                        ),
                      ],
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

class _From extends StatelessWidget {
  const _From(this.price);

  final OfferPrice price;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.end,
    children: [
      Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: 'from ',
              style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
            ),
            TextSpan(
              text: money(price.amount),
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
            ),
          ],
        ),
      ),
      Text(price.unit, style: TextStyle(fontSize: 11, color: AppColors.textSecondary)),
    ],
  );
}

/// The week around a plan: a tap takes the day. All seven stand side by side, so none hides beyond the edge.
class WeekStrip extends StatelessWidget {
  const WeekStrip({super.key, required this.week, required this.chosen, required this.onChoose});

  final List<DayLook> week;
  final DateTime? chosen;
  final ValueChanged<DateTime> onChoose;

  static (IconData, Color)? _sign(DayLook d) => switch (d) {
    DayLook(avoid: true) => (Icons.gpp_maybe_outlined, AppColors.errorText),
    DayLook(closed: [_, ...]) => (Icons.event_busy_outlined, AppColors.warningText),
    DayLook(wet: true) => (cardIcon('rainy'), AppColors.warningText),
    DayLook(icon: final String i) => (cardIcon(i), AppColors.textSecondary),
    _ => null,
  };

  @override
  Widget build(BuildContext context) => Row(
    children: [
      for (final (i, d) in week.take(7).indexed) ...[
        if (i > 0) const SizedBox(width: AppSpacing.xs),
        Expanded(
          child: _Day(look: d, sign: _sign(d), on: chosen != null && daysBetween(d.day, chosen!) == 0, onTap: () => onChoose(d.day)),
        ),
      ],
    ],
  );
}

class _Day extends StatelessWidget {
  const _Day({required this.look, required this.sign, required this.on, required this.onTap});

  final DayLook look;
  final (IconData, Color)? sign;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ink = on ? AppColors.onPrimary : AppColors.textPrimary;
    final say = [
      DateFormat('EEEE d MMMM').format(look.day),
      ?look.holiday,
      if (look.avoid) 'an area to avoid lies on it',
      if (look.closed.isNotEmpty) '${look.closed.join(' and ')} closed',
      if (look.rain case final r?) '$r percent rain',
    ].join(', ');
    return Semantics(
      button: true,
      selected: on,
      label: say,
      excludeSemantics: true,
      child: AnimatedContainer(
        duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.short,
        height: 74,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: on ? AppColors.primary : AppColors.surface,
          borderRadius: AppRadii.mdAll,
          border: Border.all(color: on ? AppColors.primary : AppColors.border),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(DateFormat('EEE').format(look.day), maxLines: 1, style: TextStyle(fontSize: 11, color: on ? ink : AppColors.textSecondary)),
                Text(
                  '${look.day.day}',
                  style: TextStyle(fontSize: 16, height: 1.25, fontWeight: FontWeight.w800, color: ink),
                ),
                const SizedBox(height: 2),
                if (sign case (final icon, final color)) Icon(icon, size: 16, color: on ? ink : color) else const SizedBox(height: 16),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The ready plans under an answer. Each opens with its map, its times and who sells it.
class BestPlansCard extends StatelessWidget {
  const BestPlansCard({super.key, required this.card});

  final Map<String, Object?> card;

  @override
  Widget build(BuildContext context) {
    final all = TownPlans.fromJson(card);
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
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.md, AppSpacing.xs),
              child: Text(
                'Trip plans for ${all.town?.name ?? 'here'}',
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
              ),
            ),
            for (final p in all.plans) PlanRowTile(p),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
              child: TextButton.icon(
                onPressed: () => unawaited(context.push(Routes.plansOf(all.town?.id, all.town?.name))),
                icon: const Icon(Iconsax.arrow_right_3, size: 16),
                label: const Text('All trip plans'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A plan as one row: under an answer, where a whole tile would take the screen.
class PlanRowTile extends StatelessWidget {
  const PlanRowTile(this.plan, {super.key});

  final ReadyPlan plan;

  @override
  Widget build(BuildContext context) {
    final first = plan.stops.where((s) => s.picture != null).firstOrNull;
    final sign = plan.verdict == null ? null : _signOf(plan.verdict!);
    return InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        unawaited(context.push(Routes.plan(plan.id), extra: plan));
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
        child: Row(
          children: [
            SightThumb(
              first?.picture,
              size: 52,
              sign: ClipRRect(
                borderRadius: AppRadii.mdAll,
                child: CategoryBand(plan.stops.firstOrNull?.category ?? 'sight', icon: plan.icon == null ? null : cardIcon(plan.icon), size: 24),
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    plan.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                  ),
                  Text(
                    ['${plan.places} places', ?hoursOf(plan)].join('  ·  '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                  ),
                  if (sign case (final icon, final color))
                    Row(
                      children: [
                        Icon(icon, size: 13, color: color),
                        const SizedBox(width: AppSpacing.xs),
                        Expanded(
                          child: Text(
                            plan.verdict!.text,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: AppColors.textPrimary),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: AppColors.textSecondary),
          ],
        ),
      ),
    );
  }
}

/// The way to the ready plans of a town, from Home, the Trip page and the guide.
class PlansDoor extends StatelessWidget {
  const PlansDoor({super.key, this.cityId, this.city, this.top = AppSpacing.md});

  final int? cityId;
  final String? city;

  /// Room above it.
  final double top;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.only(top: top),
      child: PressScale(
        child: Material(
          color: scheme.surfaceContainer,
          shape: RoundedRectangleBorder(
            borderRadius: AppRadii.lgAll,
            side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              HapticFeedback.selectionClick();
              unawaited(context.push(Routes.plansOf(cityId, city)));
            },
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Row(
                children: [
                  const IconDisc(Iconsax.routing_2, size: 42),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          city == null ? 'Ready trip plans' : 'Trip plans for $city',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                        ),
                        const SizedBox(height: 1),
                        Text('Whole days with times and the way', style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded, color: AppColors.textSecondary),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
