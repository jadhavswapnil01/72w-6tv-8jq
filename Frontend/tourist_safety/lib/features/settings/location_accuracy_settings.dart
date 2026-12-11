// lib/features/settings/location_accuracy_settings.dart
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax/iconsax.dart';

import '../../core/location/app_location.dart';
import '../../core/location/location_capabilities.dart';
import 'settings_page.dart';

/// Settings > Safety & tracking > "Location accuracy": how the phone is located, whether battery
/// saver is on (and why), the Android 12 "approximate only" case, and the opt-in cell-data sharing.
class LocationAccuracyGroup extends ConsumerWidget {
  const LocationAccuracyGroup({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final caps =
        ref.watch(locationCapabilitiesProvider).value ??
        LocationCapabilities.unknown;
    final scheme = Theme.of(context).colorScheme;

    final String status;
    if (caps.saverOn) {
      status = switch (caps.saverReason) {
        SaverReason.lowBattery =>
          'Battery saver is on automatically (battery ${caps.batteryPct}%). Accuracy is about 0.5 to 2 km.',
        SaverReason.powerSave =>
          'Battery saver is on with your phone\'s battery saver. Accuracy is about 0.5 to 2 km.',
        _ =>
          'Battery saver: cell towers and Wi-Fi only. Accuracy is about 0.5 to 2 km, features keep working.',
      };
    } else {
      status =
          'Cell towers and Wi-Fi first. GPS is used only for your SOS, live sharing, navigation and when you tap "Use GPS".';
    }

    return SettingsGroup(
      title: 'Location accuracy',
      children: [
        ListTile(
          leading: SettingsIcon(
            caps.saverOn ? Iconsax.battery_3full : Iconsax.radar_2,
            color: scheme.primary,
          ),
          title: const Text('How you are located'),
          subtitle: Text(
            '$status ${caps.cellsKnown} cell towers and ${caps.wifiKnown} Wi-Fi spots are remembered on this phone.',
          ),
        ),
        if (caps.approximateOnly)
          ListTile(
            leading: SettingsIcon(Iconsax.warning_2, color: scheme.error),
            title: const Text('Only approximate location is allowed'),
            subtitle: const Text(
              'Saarthi sees you within about 2 km. Allow precise location for exact safety checks.',
            ),
            trailing: TextButton(
              onPressed: () async {
                await AppLocation.ensurePrecise();
                ref.invalidate(locationCapabilitiesProvider);
              },
              child: const Text('Allow'),
            ),
          ),
        SwitchListTile(
          secondary: SettingsIcon(
            Iconsax.global,
            color: scheme.onSurfaceVariant,
          ),
          title: const Text('Help improve offline location'),
          subtitle: const Text(
            'Share anonymous cell-tower fixes (no name, no trail) so new areas are found without GPS. Off by default.',
          ),
          value: caps.shareCellData,
          onChanged: (on) async {
            await LocationCaps.setShareCellData(on);
            ref.invalidate(locationCapabilitiesProvider);
          },
        ),
      ],
    );
  }
}
