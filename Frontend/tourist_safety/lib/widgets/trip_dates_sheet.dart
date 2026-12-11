import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../app/theme/tokens.dart';
import '../core/ui/presentation.dart';
import '../utils/trip_dates.dart';

/// What the user chose in [showTripDatesSheet]. Null (the sheet dismissed) means: add nothing.
sealed class TripDatesChoice {
  const TripDatesChoice();
}

/// Add the place with these dates.
final class Dated extends TripDatesChoice {
  const Dated(this.range);
  final DateTimeRange range;
}

/// Add the place without dates for now ("Add dates" on its row later).
final class Undated extends TripDatesChoice {
  const Undated();
}

/// The one way a place joins the trip (spec §5.18): "When will you be in {place}?", the suggested dates as
/// a field (a tap opens the range picker), "Add to trip", and "Add without dates" where a place may be
/// undated. Dismissing adds nothing.
Future<TripDatesChoice?> showTripDatesSheet(
  BuildContext context, {
  required String place,
  required DateTimeRange suggested,
  bool allowUndated = true,
}) =>
    showQuickCard<TripDatesChoice>(
      context,
      builder: (context) => _TripDatesSheet(place: place, suggested: suggested, allowUndated: allowUndated),
    );

class _TripDatesSheet extends StatefulWidget {
  const _TripDatesSheet({required this.place, required this.suggested, required this.allowUndated});

  final String place;
  final DateTimeRange suggested;
  final bool allowUndated;

  @override
  State<_TripDatesSheet> createState() => _TripDatesSheetState();
}

class _TripDatesSheetState extends State<_TripDatesSheet> {
  late DateTimeRange _range = widget.suggested;

  Future<void> _pick() async {
    final picked = await pickTripDates(context, initial: _range, helpText: 'When will you be in ${widget.place}?');
    if (picked != null && mounted) setState(() => _range = picked);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'When will you be in ${widget.place}?',
          style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          'Saarthi uses your dates to watch the right places at the right time.',
          style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: AppSpacing.lg),
        Semantics(
          button: true,
          label: 'Dates: ${formatTripDates(_range)}, ${tripLength(_range)}. Tap to change.',
          excludeSemantics: true,
          child: Material(
            color: scheme.primary.withValues(alpha: 0.08),
            shape: RoundedRectangleBorder(
              borderRadius: AppRadii.lgAll,
              side: BorderSide(color: scheme.primary.withValues(alpha: 0.3)),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () {
                HapticFeedback.selectionClick();
                _pick();
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.md),
                child: Row(
                  children: [
                    Icon(Iconsax.calendar_1, color: scheme.primary),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            formatTripDates(_range),
                            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          Text(
                            tripLength(_range),
                            style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      'Change',
                      style: theme.textTheme.labelLarge?.copyWith(color: scheme.primary, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          onPressed: () => Navigator.pop(context, Dated(_range)),
          child: const Text('Add to trip'),
        ),
        if (widget.allowUndated)
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size.fromHeight(44)),
            onPressed: () => Navigator.pop(context, const Undated()),
            child: const Text('Add without dates'),
          ),
      ],
    );
  }
}
