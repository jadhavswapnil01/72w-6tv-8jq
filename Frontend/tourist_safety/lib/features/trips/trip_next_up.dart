import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../utils/app_colors.dart';
import '../ai/assistant/assistant_screen.dart';
import 'trip_plan.dart';

/// When [it] is over by its own times. A stay ends at check-out (11 am when none is written), something without a
/// clock takes its whole day, and something with only a start two hours.
DateTime? itemEnd(TripItem it) {
  final s = tripTime(it.start), e = tripTime(it.end);
  if (e != null && hasClock(it.end)) return e;
  final day = e ?? s;
  if (day == null) return null;
  if (it.kind == ItemKind.stay) return DateTime(day.year, day.month, day.day + (e == null ? 1 : 0), 11);
  return e == null && hasClock(it.start) ? s!.add(const Duration(hours: 2)) : DateTime(day.year, day.month, day.day + 1);
}

/// Behind them: marked, or its time is past.
bool isOver(TripItem it, DateTime now) => it.mark != null || (itemEnd(it)?.isBefore(now) ?? false);

/// What is going on now: the visit or the journey under way, else the stay. A visit without a clock can be any time
/// of its day, so it is never "now".
TripItem? itemOnNow(List<TripItem> items, DateTime now) {
  TripItem? on, stay;
  for (final it in items) {
    final s = tripTime(it.start), end = itemEnd(it);
    if (it.mark != null || s == null || end == null || s.isAfter(now) || !end.isAfter(now)) continue;
    if (it.kind == ItemKind.stay) {
      stay = it;
    } else if (hasClock(it.start)) {
      on = it;
    }
  }
  return on ?? stay;
}

/// Nobody sets out at night for what can be seen "any time today": it is shut.
bool shutNow(TripItem it, DateTime now) => it.isSight && !hasClock(it.start) && (now.hour >= 21 || now.hour < 4);

/// The day [it] can next be on. A train at two in the night belongs to the evening before, and a sight that is shut now to tomorrow; null when
/// this was its last day.
DateTime? dayAhead(TripItem it, DateTime now) {
  DateTime meant(DateTime t) => DateTime(t.year, t.month, t.day - (t.hour < 4 ? 1 : 0));
  final s = tripTime(it.start), today = meant(now);
  if (s == null) return null;
  final day = hasClock(it.start) ? meant(s) : DateTime(s.year, s.month, s.day);
  if (day.isAfter(today)) return day;
  if (!shutNow(it, now)) return today;
  final tomorrow = DateTime(today.year, today.month, today.day + 1);
  return (tripDay(it.end) ?? day).isBefore(tomorrow) ? null : tomorrow;
}

/// What comes next in a sorted plan, or null when everything is past. The hotel somebody already stays at is "next"
/// only when nothing else is left: it began first, and would hide every visit until they check out.
/// [after] is left out: it is on already.
/// Within a day what has a time comes before what can be done at any time (the server's state._next).
TripItem? nextItem(List<TripItem> items, DateTime now, {TripItem? after}) {
  TripItem? next, stay;
  int order(TripItem a, TripItem b) {
    final byDay = dayAhead(a, now)!.compareTo(dayAhead(b, now)!);
    if (byDay != 0) return byDay;
    final timed = (hasClock(a.start) ? 0 : 1) - (hasClock(b.start) ? 0 : 1);
    return timed != 0 ? timed : tripTime(a.start)!.compareTo(tripTime(b.start)!);
  }

  for (final it in items) {
    final s = tripTime(it.start), end = itemEnd(it);
    if (it.isTown || it.mark != null || s == null || end == null || end.isBefore(now) || it.id == after?.id) continue;
    if (it.kind == ItemKind.stay && s.isBefore(now)) {
      stay ??= it;
    } else if (dayAhead(it, now) != null && (next == null || order(it, next) < 0)) {
      next = it;
    }
  }
  return next ?? stay;
}

/// "in 3 h 20 min", "tomorrow", "in 2 days", "now". Without a [clock] only the days count: "today".
String untilText(DateTime at, DateTime now, {bool clock = true}) {
  final d = at.difference(now);
  if (clock && d.inHours < 24) {
    if (d.inMinutes <= 0) return 'now';
    if (d.inMinutes < 60) return 'in ${d.inMinutes} min';
    final m = d.inMinutes % 60;
    return 'in ${d.inHours} h${m >= 5 ? ' $m min' : ''}';
  }
  final days = daysBetween(now, at);
  return days <= 0 ? 'today' : (days == 1 ? 'tomorrow' : 'in $days days');
}

/// The top of the trip: what is next, when, and the help for it in one tap (the safest way there,
/// a fair fare, what to know). Show, then tell: an icon, a countdown, a place.
class TripNextUp extends StatelessWidget {
  const TripNextUp({super.key, required this.item, required this.onOpen, this.now});

  final TripItem item;
  final VoidCallback onOpen;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final t = now ?? DateTime.now();
    final at = tripTime(item.start)!;
    final timed = hasClock(item.start);
    final begun = !at.isAfter(t) && (timed || item.kind == ItemKind.stay);
    final spot = item.spot;
    final where = spot?.name ?? spot?.city;
    final city = spot?.city;
    final travel = item.kind == ItemKind.travel;
    final from = item.from?.name ?? item.from?.city;
    final actions = <(IconData, String, VoidCallback)>[
      if (where != null && !travel)
        (
          Iconsax.routing,
          'Safest way',
          () => AssistantScreen.ask(context, 'Safest way to $where${city == null ? '' : ', $city'}'),
        ),
      if (travel && from != null)
        (
          Iconsax.routing,
          'Get to $from',
          () => AssistantScreen.ask(context, 'Safest way to $from for my ${item.label}'),
        ),
      if (where != null)
        (
          Iconsax.car,
          'Fair fare',
          () => AssistantScreen.ask(context, 'Fair auto fare to ${travel ? (from ?? where) : where}'),
        ),
      if (city != null)
        (
          Iconsax.lamp_on,
          'What to know',
          () => AssistantScreen.ask(
            context,
            'What should I know before ${travel ? 'arriving in' : 'visiting'} ${travel ? city : (where ?? city)}?',
          ),
        ),
    ];
    return Material(
      color: AppColors.primary,
      borderRadius: AppRadii.lgAll,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: AppColors.onPrimary.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(item.icon, color: AppColors.onPrimary, size: 22),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          begun ? 'Now' : 'Next · ${untilText(at, t, clock: timed)}',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.3,
                            color: AppColors.onPrimary.withValues(alpha: 0.85),
                          ),
                        ),
                        Text(
                          item.label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.onPrimary),
                        ),
                        Text(
                          [
                            whenText(item.start),
                            if (travel && from != null) 'from $from',
                            if (!travel && city != null) city,
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12.5, color: AppColors.onPrimary.withValues(alpha: 0.85)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (actions.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.md),
                Row(
                  children: [
                    for (final (i, a) in actions.take(3).indexed) ...[
                      if (i > 0) const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: _Action(icon: a.$1, label: a.$2, onTap: a.$3),
                      ),
                    ],
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: AppColors.onPrimary.withValues(alpha: 0.14),
    borderRadius: BorderRadius.circular(12),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
        child: Column(
          children: [
            Icon(icon, size: 18, color: AppColors.onPrimary),
            const SizedBox(height: 4),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppColors.onPrimary),
            ),
          ],
        ),
      ),
    ),
  );
}
