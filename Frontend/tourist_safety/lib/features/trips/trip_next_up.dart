import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../utils/app_colors.dart';
import '../ai/assistant/assistant_screen.dart';
import 'trip_plan.dart';

/// The item that comes next (or is happening now), from a sorted plan; null when everything is past.
TripItem? nextItem(List<TripItem> items, DateTime now) {
  TripItem? best;
  DateTime? bestAt;
  for (final it in items) {
    final s = tripTime(it.start), e = tripTime(it.end);
    if (s == null) continue;
    final over = (e ?? s.add(const Duration(hours: 2))).isBefore(now);
    if (over) continue;
    if (bestAt == null || s.isBefore(bestAt)) {
      best = it;
      bestAt = s;
    }
  }
  return best;
}

/// "in 3 h 20 min", "in 2 days", "now".
String untilText(DateTime at, DateTime now) {
  final d = at.difference(now);
  if (d.inMinutes <= 0) return 'now';
  if (d.inMinutes < 60) return 'in ${d.inMinutes} min';
  if (d.inHours < 24) {
    final m = d.inMinutes % 60;
    return 'in ${d.inHours} h${m >= 5 ? ' $m min' : ''}';
  }
  final days = (d.inHours / 24).round();
  return days == 1 ? 'tomorrow' : 'in $days days';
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
    final when = untilText(at, t);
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
                      color: Colors.white.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(item.icon, color: Colors.white, size: 22),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          when == 'now' ? 'Now' : 'Next · $when',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.3,
                            color: Colors.white.withValues(alpha: 0.85),
                          ),
                        ),
                        Text(
                          item.label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Colors.white),
                        ),
                        Text(
                          [
                            '${dayText(at)}, ${clockText(item.start)}',
                            if (travel && from != null) 'from $from',
                            if (!travel && city != null) city,
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12.5, color: Colors.white.withValues(alpha: 0.85)),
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
    color: Colors.white.withValues(alpha: 0.16),
    borderRadius: BorderRadius.circular(12),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
        child: Column(
          children: [
            Icon(icon, size: 18, color: Colors.white),
            const SizedBox(height: 4),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Colors.white),
            ),
          ],
        ),
      ),
    ),
  );
}
