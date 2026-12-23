// How well the phone knows where it is: one pill on the map, and the card behind it with ONE exact fix on request
// (never continuous GPS) and the battery saver.
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:geolocator/geolocator.dart';

import 'location_service.dart';
import 'position_pill.dart';

class LocationAccuracyPill extends StatelessWidget {
  const LocationAccuracyPill({super.key, this.onGetExact});

  /// Called by the card's "Get exact location once". Defaults to one [LocationService.precise].
  final Future<void> Function()? onGetExact;

  @override
  Widget build(BuildContext context) {
    final svc = LocationService.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([svc.lastFix, svc.saverMode, svc.grantState, svc.finding]),
      builder: (context, _) {
        final fix = svc.lastFix.value;
        final search = svc.finding.value;
        if (fix == null && search == null) return const SizedBox.shrink();
        return PositionPill(
          fix: fix,
          search: search,
          saving: svc.saverMode.value,
          onlyApproximate: svc.grantState.value == LocationGrant.approximate,
          onTap: () => unawaited(showLocationAccuracySheet(context, onGetExact: onGetExact)),
        );
      },
    );
  }
}

Future<void> showLocationAccuracySheet(BuildContext context, {Future<void> Function()? onGetExact}) {
  final svc = LocationService.instance;
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: ListenableBuilder(
          listenable: Listenable.merge([svc.lastFix, svc.preference, svc.saverMode, svc.grantState]),
          builder: (context, _) {
            final theme = Theme.of(context);
            final fix = svc.lastFix.value;
            final approxGrant = svc.grantState.value == LocationGrant.approximate;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('How your location is found', style: theme.textTheme.titleLarge),
                const SizedBox(height: 8),
                Text(
                  fix == null
                      ? 'No position yet.'
                      : fix.isApproximate
                          ? 'Roughly (${fix.accuracyLabel}), from cell towers and Wi-Fi. That uses very little battery.'
                          : 'To about ${PositionPill.distance(fix.accuracyM)}, from GPS.',
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 8),
                Text(
                  'GPS is only switched on for your own SOS, live location sharing and navigation.',
                  style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 16),
                if (approxGrant)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: FilledButton.tonalIcon(
                      onPressed: Geolocator.openAppSettings,
                      icon: const Icon(Icons.my_location),
                      label: const Text('Allow precise location in Settings'),
                    ),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: FilledButton.tonalIcon(
                      onPressed: () async {
                        Navigator.of(context).pop();
                        await (onGetExact ?? () async => svc.precise())();
                      },
                      icon: const Icon(Icons.gps_fixed),
                      label: const Text('Get exact location once'),
                    ),
                  ),
                Text('Battery saver', style: theme.textTheme.titleSmall),
                const SizedBox(height: 8),
                SegmentedButton<PowerPreference>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: PowerPreference.auto, label: Text('Auto')),
                    ButtonSegment(value: PowerPreference.normal, label: Text('Off')),
                    ButtonSegment(value: PowerPreference.saver, label: Text('On')),
                  ],
                  selected: {svc.preference.value},
                  onSelectionChanged: (s) => svc.setPreference(s.first),
                ),
                const SizedBox(height: 8),
                Text(
                  'Auto turns on when the battery is at 20% or less, or Android battery saver is on. '
                  'Features keep working with lower accuracy and fewer updates.',
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}
