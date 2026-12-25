// lib/features/trips/move_sheet.dart
//
// Something of the trip on another day: every day says what it holds and at what time this would find its place there.
import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/presentation.dart';
import '../../utils/app_colors.dart';
import '../plans/day_plan.dart' show clockOf;
import 'plan_row.dart';
import 'trip_changes.dart';
import 'trip_day.dart';
import 'trip_plan.dart';
import 'trip_sections.dart';
import 'trip_towns.dart';

/// Asks for the day and puts [item] there, with Undo.
Future<bool> moveItem(BuildContext context, TripItem item, TripPlan plan, TripSections s, DateTime now) async {
  var pick = await showQuickCard<({DateTime? day, bool other})>(
    context,
    builder: (_) => MoveSheet(item: item, plan: plan, s: s, now: now),
  );
  if (pick == null || !context.mounted) return false;
  if (pick.other) {
    final day = await showDatePicker(
      context: context,
      helpText: 'Which day?',
      initialDate: s.last == null || s.last!.isBefore(s.day) ? s.day : s.last!,
      firstDate: s.day,
      lastDate: DateTime(now.year + 2, 12, 31),
    );
    if (day == null || !context.mounted) return false;
    pick = (day: day, other: false);
  }
  final day = pick.day, t = day == null ? null : timeOn(plan, item, day, now);
  return TripChanges.instance.apply(
    context,
    (p) => switch (p.items.where((i) => i.id == item.id).firstOrNull) {
      final it? => movedTo(p, it, day, now),
      null => p,
    },
    said: day == null ? '${item.label} is under Any day now' : 'Moved to ${[_name(day, s.day), if (t != null) clockOf(t)].join(', ')}',
  );
}

String _name(DateTime day, DateTime today) => switch (daysBetween(today, day)) {
  0 => 'today',
  1 => 'tomorrow',
  _ => dayText(day),
};

class MoveSheet extends StatelessWidget {
  const MoveSheet({super.key, required this.item, required this.plan, required this.s, required this.now});

  final TripItem item;
  final TripPlan plan;
  final TripSections s;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final own = tripDay(item.start), first = s.first == null || s.first!.isBefore(s.day) ? s.day : s.first!;
    final n = s.last == null ? 0 : daysBetween(first, s.last!) + 1;
    final its = {for (final (d, its) in plan.byDay()) d: its};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Move to another day',
          style: TextStyle(fontSize: 18, height: 1.25, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
        ),
        Text(
          item.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 13.5, height: 1.4, color: AppColors.textSecondary),
        ),
        const SizedBox(height: AppSpacing.sm),
        for (var i = 0; i < n.clamp(0, 30); i++)
          if (DateTime(first.year, first.month, first.day + i) case final d when d != own) _day(context, d, its[d] ?? const []),
        _Choice(
          lead: const IconDisc(Iconsax.calendar_1, size: 40),
          title: 'Another date',
          onTap: () => Navigator.pop(context, (day: null, other: true)),
        ),
        if (own != null)
          _Choice(
            lead: IconDisc(Iconsax.clock, size: 40, color: AppColors.textSecondary),
            title: 'Any day',
            line: 'Decide later',
            onTap: () => Navigator.pop(context, (day: null, other: false)),
          ),
      ],
    );
  }

  Widget _day(BuildContext context, DateTime d, List<TripItem> its) {
    final t = timeOn(plan, item, d, now), near = daysBetween(s.day, d), visits = its.where((i) => i.isSight).length;
    // Which day fits: the one on which they are around it anyway.
    final others = plan.withItems([for (final i in plan.items) if (i.id != item.id) i]), towns = townsOn(others, d);
    final there = item.spot?.placed == true && towns.any((t) => t.placed) && awayFrom(others, item.spot!, d) == null;
    return _Choice(
      lead: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.3,
        child: SizedBox(
          width: 40,
          child: Column(
            children: [
              Text(
                DateFormat('EEE').format(d),
                style: TextStyle(fontSize: 11, height: 1.2, fontWeight: FontWeight.w700, color: AppColors.primary),
              ),
              Text(
                '${d.day}',
                style: TextStyle(fontSize: 18, height: 1.2, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
              ),
            ],
          ),
        ),
      ),
      title: [if (near == 0) 'Today' else if (near == 1) 'Tomorrow', ?(townsWords(towns) ?? dayCities(its))].join('  ·  '),
      line: visits == 0 ? 'Free' : '$visits ${visits == 1 ? 'place' : 'places'}',
      fits: there,
      time: t == null ? null : clockOf(t),
      onTap: () => Navigator.pop(context, (day: d, other: false)),
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({required this.lead, required this.title, required this.onTap, this.line, this.time, this.fits = false});

  final Widget lead;
  final String title;
  final String? line, time;

  /// They are near it that day.
  final bool fits;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: AppRadii.mdAll,
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Row(
        children: [
          lead,
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (title.isNotEmpty)
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14.5, height: 1.3, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                  ),
                if (line != null || fits)
                  Row(
                    children: [
                      if (fits) ...[
                        Icon(Iconsax.location_tick, size: 13, color: AppColors.primary),
                        const SizedBox(width: 4),
                        Text(
                          'You are nearby',
                          style: TextStyle(fontSize: 12.5, height: 1.4, fontWeight: FontWeight.w600, color: AppColors.primary),
                        ),
                        if (line != null) Text('  ·  ', style: TextStyle(fontSize: 12.5, height: 1.4, color: AppColors.textSecondary)),
                      ],
                      if (line != null)
                        Flexible(
                          child: Text(
                            line!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12.5, height: 1.4, color: AppColors.textSecondary),
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
          if (time != null)
            Text(
              time!,
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.primary),
            ),
          const SizedBox(width: AppSpacing.sm),
          Icon(Iconsax.arrow_right_3, size: 16, color: AppColors.textHint),
        ],
      ),
    ),
  );
}
