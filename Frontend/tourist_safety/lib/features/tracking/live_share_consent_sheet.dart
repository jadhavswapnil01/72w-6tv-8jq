// lib/features/tracking/live_share_consent_sheet.dart
import 'package:material_ui/material_ui.dart';

import '../../core/location/location_service.dart';

class LiveShareChoice {
  const LiveShareChoice({required this.withPolice, required this.duration});
  final bool withPolice;
  final Duration duration;
}

/// Asked before every "Share location": who sees it and for how long. Police is OFF by default.
Future<LiveShareChoice?> showLiveShareSheet(BuildContext context, String groupName) {
  return showModalBottomSheet<LiveShareChoice>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _Sheet(groupName: groupName),
  );
}

class _Sheet extends StatefulWidget {
  const _Sheet({required this.groupName});
  final String groupName;

  @override
  State<_Sheet> createState() => _SheetState();
}

class _SheetState extends State<_Sheet> {
  bool _police = false;
  Duration _duration = const Duration(hours: 4);

  static const _options = {
    '1 hour': Duration(hours: 1),
    '4 hours': Duration(hours: 4),
    '12 hours': Duration(hours: 12),
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final saver = LocationService.instance.saverMode.value;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(24, 0, 24, 24 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Share live location with ${widget.groupName}', style: theme.textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              'Members of this group see where you are on a map until sharing ends. '
              'You can stop at any time.',
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            Text('Share for', style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final e in _options.entries)
                  ChoiceChip(
                    label: Text(e.key),
                    selected: _duration == e.value,
                    onSelected: (_) => setState(() => _duration = e.value),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _police,
              onChanged: (v) => setState(() => _police = v),
              title: const Text('Also share with police'),
              subtitle: const Text('Off unless you choose it. Police can then see your location while sharing.'),
            ),
            const SizedBox(height: 4),
            Text(
              saver
                  ? 'Battery saver is on: location updates are less frequent and less exact.'
                  : 'Uses GPS about every 15 seconds while you move. Turn on battery saver to use less.',
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () => Navigator.pop(context, LiveShareChoice(withPolice: _police, duration: _duration)),
                icon: const Icon(Icons.share_location),
                label: const Text('Start sharing'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
