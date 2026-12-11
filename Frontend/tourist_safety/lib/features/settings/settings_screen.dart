import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/routes.dart';
import '../../services/tour_service.dart';
import '../../utils/app_colors.dart';
import '../../utils/theme_manager.dart';
import '../ai/ui/model_hub_logic.dart' show sizeLabel;
import '../guardian/guardian_providers.dart';
import '../update/update_service.dart';
import '../update/update_sheet.dart';
import 'settings_device.dart';
import 'settings_page.dart';
import 'tracking_presets.dart';

/// Settings: every area with where it stands, one tap from changing it.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({
    super.key,
    this.device = const PhoneSettingsDevice(),
    this.onOpen,
    this.developerAlwaysVisible = kDebugMode,
  });

  final SettingsDevice device;

  /// Debug builds list Developer from the start; release builds after 7 taps on the version.
  final bool developerAlwaysVisible;

  /// Opens a route (default: pushed with go_router).
  final ValueChanged<String>? onOpen;

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen>
    with WidgetsBindingObserver {
  TrackingPrefs? _prefs;
  bool? _notifications;
  String? _model;
  int? _storage;
  String? _version;
  bool? _scanner;
  bool _devUnlocked = false;
  int _versionTaps = 0;

  static const _devUnlockedKey = 'dev_unlocked';
  static const _tapsToUnlock = 7;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _loadDevUnlocked();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Back from the phone's notification settings (or a page opened from here): read again.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    final d = widget.device;
    Future<T?> safe<T>(Future<T> Function() f) async {
      try {
        return await f();
      } catch (e) {
        debugPrint('[settings] $e');
        return null;
      }
    }

    final results = await Future.wait<Object?>([
      safe<TrackingPrefs>(d.trackingPrefs),
      safe<bool>(d.notificationsAllowed),
      safe<String?>(d.offlineModel),
      safe<int>(() async => (await d.storage()).total),
      safe<String>(d.appVersion),
    ]);
    if (!mounted) return;
    setState(() {
      _prefs = results[0] as TrackingPrefs?;
      _notifications = results[1] as bool?;
      _model = results[2] as String?;
      _storage = results[3] as int?;
      _version = results[4] as String?;
    });
  }

  // Read on its own: a slow preferences store must not hold up the rest of the screen.
  Future<void> _loadDevUnlocked() async {
    try {
      final unlocked =
          (await SharedPreferences.getInstance()).getBool(_devUnlockedKey) ??
          false;
      if (mounted && unlocked != _devUnlocked)
        setState(() => _devUnlocked = unlocked);
    } catch (e) {
      debugPrint('[settings] $e');
    }
  }

  /// Seven taps on the version unlock the developer page (spec §5.10), Android-style.
  Future<void> _onVersionTap() async {
    if (_devUnlocked || widget.developerAlwaysVisible) return;
    _versionTaps++;
    final left = _tapsToUnlock - _versionTaps;
    final messenger = ScaffoldMessenger.of(context);
    if (left > 0) {
      if (left <= 3) {
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                '$left more ${left == 1 ? 'tap' : 'taps'} to developer options',
              ),
            ),
          );
      }
      return;
    }
    setState(() => _devUnlocked = true);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text('Developer options unlocked')),
      );
    await (await SharedPreferences.getInstance()).setBool(
      _devUnlockedKey,
      true,
    );
  }

  Future<void> _open(String route) async {
    final open = widget.onOpen;
    if (open != null) {
      open(route);
      return;
    }
    await context.push(route);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(guardianStatusProvider).value;
    final scanner = _scanner ?? status?.scannerEnabled ?? true;
    final prefs = _prefs;
    final protection = switch (status) {
      null => null,
      GuardianStatus(enabled: false) => 'protection paused',
      GuardianStatus(running: false) => 'protection waiting',
      _ => 'protection on',
    };
    final safety = [
      if (prefs != null)
        '${modeLabel(prefs.mode)}${isCustom(prefs) ? ' (custom)' : ''}',
      ?protection,
    ].join(' · ');

    return SettingsPage(
      title: 'Settings',
      children: [
        SettingsGroup(
          title: 'Protection',
          children: [
            ListTile(
              leading: const SettingsIcon(Iconsax.shield_tick),
              title: const Text('Safety & tracking'),
              subtitle: Text(
                safety.isEmpty
                    ? 'How often your safety score is checked'
                    : safety,
              ),
              trailing: const Icon(Iconsax.arrow_right_3, size: 18),
              onTap: () => _open(Routes.settingsSafety),
            ),
            ListTile(
              leading: SettingsIcon(Iconsax.radar_2, color: AppColors.warning),
              title: const Text('Emergency mesh'),
              subtitle: Text(
                scanner
                    ? 'Listening for SOS from phones nearby'
                    : 'Not listening for SOS from phones nearby',
              ),
              trailing: Switch(
                key: const ValueKey('mesh-switch'),
                value: scanner,
                onChanged: (on) async {
                  setState(() => _scanner = on);
                  try {
                    await widget.device.setScanner(on);
                  } catch (e) {
                    debugPrint('[settings] scanner: $e');
                    if (mounted) setState(() => _scanner = !on);
                  }
                },
              ),
              onTap: () => _open(Routes.mesh),
            ),
            ListTile(
              leading: const SettingsIcon(Iconsax.lock_1),
              title: const Text('Permissions & battery'),
              subtitle: const Text(
                'Location, Bluetooth, notifications, battery and autostart',
              ),
              trailing: const Icon(Iconsax.arrow_right_3, size: 18),
              onTap: () => _open(Routes.settingsPermissions),
            ),
          ],
        ),
        SettingsGroup(
          title: 'Alerts',
          children: [
            ListTile(
              leading: SettingsIcon(
                Iconsax.notification,
                color: _notifications == false ? AppColors.error : null,
              ),
              title: const Text('Notifications'),
              subtitle: Text(switch (_notifications) {
                true => 'Allowed',
                false =>
                  'Off. Alerts and SOS from your group will not reach you',
                null => 'Alerts, SOS and messages',
              }),
              trailing: const Icon(Iconsax.export_3, size: 18),
              onTap: () async {
                try {
                  await widget.device.openNotificationSettings();
                } catch (e) {
                  debugPrint('[settings] notification settings: $e');
                }
              },
            ),
          ],
        ),
        SettingsGroup(
          title: 'Assistant and data',
          children: [
            ListTile(
              leading: const SettingsIcon(Iconsax.cpu),
              title: const Text('Offline assistant'),
              subtitle: Text(
                _model ?? 'Not set up. Lets Saarthi answer with no internet',
              ),
              trailing: const Icon(Iconsax.arrow_right_3, size: 18),
              onTap: () => _open(Routes.models),
            ),
            ListTile(
              leading: const SettingsIcon(Iconsax.message_question),
              title: const Text('Saarthi settings'),
              subtitle: const Text(
                'Tools, answer length, what Saarthi may share',
              ),
              trailing: const Icon(Iconsax.arrow_right_3, size: 18),
              onTap: () => _open(Routes.saarthiSettings),
            ),
            ListTile(
              leading: const SettingsIcon(Iconsax.folder_2),
              title: const Text('Storage & data'),
              subtitle: Text(
                _storage == null
                    ? 'What Saarthi keeps on this phone'
                    : '${sizeLabel(_storage!)} used',
              ),
              trailing: const Icon(Iconsax.arrow_right_3, size: 18),
              onTap: () => _open(Routes.settingsStorage),
            ),
            ListTile(
              leading: const SettingsIcon(Iconsax.shield_security),
              title: const Text('Privacy & data'),
              subtitle: const Text('Consents, download or delete your data'),
              trailing: const Icon(Iconsax.arrow_right_3, size: 18),
              onTap: () => _open(Routes.settingsPrivacy),
            ),
          ],
        ),
        const SettingsGroup(title: 'Appearance', children: [_ThemeChoice()]),
        SettingsGroup(
          title: 'About',
          children: [
            ListTile(
              leading: const SettingsIcon(Iconsax.lamp_on),
              title: const Text('Replay the tour'),
              subtitle: const Text(
                'Shows you around each screen and its buttons again',
              ),
              trailing: const Icon(Iconsax.arrow_right_3, size: 18),
              onTap: () async {
                HapticFeedback.selectionClick();
                await TourService().replay();
                if (!context.mounted) return;
                context.go(Routes.home);
              },
            ),
            ListTile(
              leading: const SettingsIcon(Iconsax.refresh),
              title: const Text('Check for updates'),
              subtitle: const Text('Looks for a newer version of Saarthi'),
              onTap: () async {
                HapticFeedback.selectionClick();
                final offer = await UpdateService.instance.checkIfDue(force: true);
                if (!context.mounted) return;
                if (offer == null) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Saarthi is up to date.')),
                  );
                  return;
                }
                await showUpdateFlow(context, offer);
              },
            ),
            ListTile(
              leading: const SettingsIcon(Iconsax.info_circle),
              title: const Text('About Saarthi'),
              // Taps on the version line count toward developer options; the rest of the row opens About.
              subtitle: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _version == null ? null : _onVersionTap,
                child: Text(
                  _version == null ? 'Version, licenses' : 'Version $_version',
                ),
              ),
              onTap: () => showAboutDialog(
                context: context,
                applicationName: 'Saarthi',
                applicationVersion: _version,
                applicationLegalese:
                    'Travel safety for tourists: live safety scores, alerts, group SOS and an offline assistant.\n\n'
                    'Cell tower locations: OpenCelliD (CC BY-SA 4.0). Place names: GeoNames (CC BY 4.0).',
              ),
            ),
            if (_devUnlocked || widget.developerAlwaysVisible)
              ListTile(
                leading: const SettingsIcon(Iconsax.code),
                title: const Text('Developer'),
                subtitle: const Text(
                  'Act offline, chat relay mode, radio and cell details',
                ),
                trailing: const Icon(Iconsax.arrow_right_3, size: 18),
                onTap: () => _open(Routes.settingsDeveloper),
              ),
          ],
        ),
      ],
    );
  }
}

class _ThemeChoice extends StatelessWidget {
  const _ThemeChoice();

  @override
  Widget build(BuildContext context) {
    final themes = ThemeManager();
    return ListenableBuilder(
      listenable: themes,
      builder: (context, _) {
        // Icons only where there is room; the label always shrinks instead of wrapping.
        final room =
            MediaQuery.sizeOf(context).width >= 360 &&
            MediaQuery.textScalerOf(context).scale(14) <= 17;
        Widget label(String t) =>
            FittedBox(fit: BoxFit.scaleDown, child: Text(t, maxLines: 1));
        return Padding(
          padding: const EdgeInsets.all(12),
          child: SizedBox(
            width: double.infinity,
            child: SegmentedButton<AppThemeMode>(
              segments: [
                ButtonSegment(
                  value: AppThemeMode.system,
                  label: label('System'),
                  icon: room ? const Icon(Iconsax.mobile, size: 18) : null,
                ),
                ButtonSegment(
                  value: AppThemeMode.light,
                  label: label('Light'),
                  icon: room ? const Icon(Iconsax.sun_1, size: 18) : null,
                ),
                ButtonSegment(
                  value: AppThemeMode.dark,
                  label: label('Dark'),
                  icon: room ? const Icon(Iconsax.moon, size: 18) : null,
                ),
              ],
              selected: {themes.themeMode},
              showSelectedIcon: false,
              onSelectionChanged: (s) {
                HapticFeedback.selectionClick();
                themes.setThemeMode(s.first);
              },
            ),
          ),
        );
      },
    );
  }
}
