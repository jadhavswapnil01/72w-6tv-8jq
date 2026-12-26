// lib/features/trips/trip_header.dart
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../utils/app_colors.dart';
import 'day_line.dart';
import 'trip_plan.dart';
import 'trip_sections.dart';

/// Where the trip stands, in one line, and its days.
class TripHead extends StatelessWidget {
  const TripHead({super.key, required this.s, required this.onDay});

  final TripSections s;
  final ValueChanged<DateTime> onDay;

  @override
  Widget build(BuildContext context) {
    final a = s.first, b = s.last;
    if (a == null || b == null) return const SizedBox.shrink();
    final away = daysBetween(s.day, a);
    final head = switch (s.stage) {
      TripStage.on => s.days == 1 ? 'Today' : 'Day ${s.dayNumber} of ${s.days}',
      TripStage.before => away == 1 ? 'Tomorrow' : 'In $away days',
      _ => 'Over',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.end,
          spacing: AppSpacing.md,
          children: [
            Text(head, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, height: 1.2, color: AppColors.textPrimary)),
            Text(
              a == b ? dayText(a) : '${dayText(a)} to ${dayText(b)}',
              style: TextStyle(fontSize: 12.5, height: 1.6, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
            ),
          ],
        ),
        if (s.days > 1) ...[
          const SizedBox(height: AppSpacing.sm),
          DayStrip(
            key: ValueKey('$a $b'),
            first: a,
            last: b,
            today: s.day,
            items: {
              for (final (d, its) in s.earlier) d: its,
              s.day: [...s.today, ?s.tonight],
              for (final (d, its) in s.coming) d: its,
            },
            onDay: onDay,
          ),
        ],
      ],
    );
  }
}

/// What can be done with the whole trip.
enum TripDo { add, import, change, dates, name, all, end }

class TripMenu extends StatelessWidget {
  const TripMenu({super.key, required this.title, required this.can});

  final String title;
  final Set<TripDo> can;

  static (IconData, String, String) _words(TripDo d) => switch (d) {
    TripDo.add => (Iconsax.add_circle, 'Add something', 'A journey, a stay or a place'),
    TripDo.import => (Iconsax.document_upload, 'Import tickets', 'A photo, a PDF, a message'),
    TripDo.change => (Iconsax.magic_star, 'Change it with Saarthi', 'Say what should be different'),
    TripDo.dates => (Iconsax.calendar_edit, 'Move the dates', 'Some days later or earlier'),
    TripDo.name => (Iconsax.edit_2, 'Name this trip', 'Else it is named after its towns'),
    TripDo.all => (Iconsax.routing_2, 'Your trips', 'What comes, and those that are over'),
    TripDo.end => (Iconsax.flag, 'End this trip', 'It stays under your trips'),
  };

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
      const SizedBox(height: AppSpacing.sm),
      for (final d in TripDo.values)
        if (can.contains(d))
          InkWell(
            borderRadius: AppRadii.mdAll,
            onTap: () => Navigator.pop(context, d),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm + 2),
              child: Row(
                children: [
                  IconDisc(_words(d).$1, size: 38),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_words(d).$2, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                        Text(_words(d).$3, style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
    ],
  );
}
