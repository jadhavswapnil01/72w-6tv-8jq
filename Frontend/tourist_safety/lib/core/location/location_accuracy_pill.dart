// lib/core/location/location_accuracy_pill.dart
//
// The short, visible note for "approximate (cell/Wi-Fi) to save battery". Shows nothing when the
// fix is precise and saver is off. Tapping explains and offers ONE exact fix (never continuous GPS).
import 'package:material_ui/material_ui.dart';
import 'package:geolocator/geolocator.dart';

import 'location_service.dart';

class LocationAccuracyPill extends StatelessWidget {
  const LocationAccuracyPill({super.key, this.onGetExact});

  /// Called by the sheet's "Get exact location now". Defaults to one [LocationService.precise].
  final Future<void> Function()? onGetExact;

  @override
  Widget build(BuildContext context) {
    final svc = LocationService.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([svc.lastFix, svc.saverMode, svc.grantState]),
      builder: (context, _) {
        final fix = svc.lastFix.value;
        final saver = svc.saverMode.value;
        final approxGrant = svc.grantState.value == LocationGrant.approximate;
        if (fix == null || !(fix.isApproximate || saver || approxGrant)) return const SizedBox.shrink();

        final scheme = Theme.of(context).colorScheme;
        final text = approxGrant
            ? 'Approximate only · ${fix.accuracyLabel}'
            : saver
                ? 'Battery saver · ${fix.accuracyLabel}'
                : 'Approximate · ${fix.accuracyLabel}';
        return Material(
          color: scheme.surfaceContainerHigh,
          elevation: 2,
          shape: const StadiumBorder(),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: () => showLocationAccuracySheet(context, onGetExact: onGetExact),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(saver ? Icons.battery_saver : Icons.gps_not_fixed, size: 16, color: scheme.primary),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelMedium),
                  ),
                ],
              ),
            ),
          ),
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
                      : 'Right now Saarthi knows roughly where you are (${fix.accuracyLabel}) from cell towers '
                          'and Wi-Fi. That uses very little battery.',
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
