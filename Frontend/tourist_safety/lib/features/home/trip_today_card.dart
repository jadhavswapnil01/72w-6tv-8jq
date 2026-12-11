// NEW FILE  ->  lib/features/home/trip_today_card.dart
//
// Home had no itinerary/"today" summary (C-HOME 2). This card shows the stop the traveller is at
// today, else the next upcoming stop, with its safety score; empty and loading states included.
// `pickTripFocus` is pure so it can be unit-tested.
import 'package:material_ui/material_ui.dart';
import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart';
import 'package:skeletonizer/skeletonizer.dart';

import '../../app/theme/tokens.dart';
import '../../utils/app_colors.dart';

enum TripPhase { now, next }

typedef TripFocus = ({Map<String, dynamic> stop, TripPhase phase, int daysUntil});

DateTime? _date(Object? v) => v is String ? DateTime.tryParse(v) : null;
DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

/// The stop whose dates include today, else the nearest one that starts later. Null when none.
TripFocus? pickTripFocus(List<Map<String, dynamic>> stops, DateTime now) {
  final today = _day(now);
  Map<String, dynamic>? best;
  DateTime? bestStart;
  for (final s in stops) {
    final a = _date(s['date_range_start']);
    if (a == null) continue;
    final start = _day(a);
    final end = _day(_date(s['date_range_end']) ?? a);
    if (!today.isBefore(start) && !today.isAfter(end)) return (stop: s, phase: TripPhase.now, daysUntil: 0);
    if (start.isAfter(today) && (bestStart == null || start.isBefore(bestStart))) {
      best = s;
      bestStart = start;
    }
  }
  if (best == null || bestStart == null) return null;
  return (stop: best, phase: TripPhase.next, daysUntil: bestStart.difference(today).inDays);
}

Color tripScoreColor(int score) {
  if (score >= 85) return AppColors.success;
  if (score >= 70) return AppColors.warning;
  if (score >= 50) return const Color(0xFFEA580C);
  return AppColors.error;
}

class TripTodayCard extends StatelessWidget {
  const TripTodayCard({super.key, required this.destinations, required this.onOpen, this.now});

  /// Null while loading.
  final List<Map<String, dynamic>>? destinations;
  final VoidCallback onOpen;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final list = destinations;

    Widget card({
      required IconData icon,
      required String kicker,
      required String title,
      String? subtitle,
      int? score,
    }) {
      final tint = score == null ? scheme.primary : tripScoreColor(score);
      return Material(
        color: scheme.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.lgAll,
          side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.14), shape: BoxShape.circle),
                  child: Icon(icon, color: scheme.primary, size: 22),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        kicker,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.4,
                        ),
                      ),
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      if (subtitle != null)
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                    ],
                  ),
                ),
                if (score != null) ...[
                  const SizedBox(width: AppSpacing.sm),
                  Semantics(
                    label: 'Safety score $score',
                    excludeSemantics: true,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm + 2, vertical: AppSpacing.xs),
                      decoration: BoxDecoration(color: tint.withValues(alpha: 0.14), borderRadius: AppRadii.pillAll),
                      child: Text(
                        '$score',
                        style: theme.textTheme.labelLarge?.copyWith(color: tint, fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
                ],
                const SizedBox(width: AppSpacing.xs),
                Icon(Iconsax.arrow_right_3, size: 18, color: scheme.onSurfaceVariant),
              ],
            ),
          ),
        ),
      );
    }

    if (list == null) {
      return Skeletonizer(
        child: card(icon: Iconsax.map_1, kicker: 'TODAY', title: 'Destination name here', subtitle: '12 Dec to 15 Dec', score: 80),
      );
    }
    final focus = pickTripFocus(list, now ?? DateTime.now());
    if (focus == null) {
      return card(
        icon: Iconsax.map_1,
        kicker: 'YOUR TRIP',
        title: list.isEmpty ? 'Plan your trip' : 'No upcoming stops',
        subtitle: 'Add places to see their safety scores and warnings',
      );
    }
    final stop = focus.stop;
    final start = _date(stop['date_range_start']);
    final end = _date(stop['date_range_end']);
    final fmt = DateFormat('d MMM');
    final when = start == null ? null : (end == null || _day(end) == _day(start) ? fmt.format(start) : '${fmt.format(start)} to ${fmt.format(end)}');
    final city = (stop['city'] as String?)?.trim();
    return card(
      icon: Iconsax.location,
      kicker: focus.phase == TripPhase.now
          ? 'TODAY'
          : focus.daysUntil == 1
              ? 'TOMORROW'
              : 'IN ${focus.daysUntil} DAYS',
      title: '${stop['name'] ?? 'Destination'}',
      subtitle: [if (city != null && city.isNotEmpty) city, ?when].join(' · '),
      score: (stop['safety_score'] as num?)?.toInt(),
    );
  }
}
