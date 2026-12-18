import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax/iconsax.dart';
import 'package:saarthi_core/saarthi_core.dart';

import '../../app/theme/tokens.dart';
import '../../utils/app_colors.dart';
import '../guardian/guardian_providers.dart';
import 'area_alerts_tile.dart';
import 'location_accuracy_settings.dart';
import 'shake_sos_tile.dart';
import 'settings_device.dart';
import 'settings_page.dart';
import 'tracking_presets.dart';

/// Settings > Safety & tracking: protection on or paused, and how often the score is checked.
class SafetySettingsScreen extends ConsumerStatefulWidget {
  const SafetySettingsScreen({
    super.key,
    this.device = const PhoneSettingsDevice(),
  });

  final SettingsDevice device;

  @override
  ConsumerState<SafetySettingsScreen> createState() =>
      _SafetySettingsScreenState();
}

class _SafetySettingsScreenState extends ConsumerState<SafetySettingsScreen> {
  TrackingPrefs? _prefs;
  bool? _protection;

  @override
  void initState() {
    super.initState();
    widget.device.trackingPrefs().then(
      (p) {
        if (mounted) setState(() => _prefs = p);
      },
      onError: (Object e) {
        debugPrint('[settings] tracking prefs: $e');
        if (mounted) setState(() => _prefs = presetFor(TrackingMode.balanced));
      },
    );
  }

  Future<void> _save(TrackingPrefs p) async {
    setState(() => _prefs = p);
    try {
      await widget.device.setTrackingPrefs(p);
    } catch (e) {
      debugPrint('[settings] save tracking prefs: $e');
    }
  }

  TrackingPrefs _with({double? distance, double? staleness}) {
    final p = _prefs!;
    return TrackingPrefs(
      mode: p.mode,
      distanceMultiplier: distance ?? p.distanceMultiplier,
      stalenessMultiplier: staleness ?? p.stalenessMultiplier,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final status = ref.watch(guardianStatusProvider).value;
    final on = _protection ?? status?.enabled ?? false;
    final prefs = _prefs;

    return SettingsPage(
      title: 'Safety & tracking',
      children: [
        SettingsGroup(
          title: 'Protection',
          children: [
            SwitchListTile(
              key: const ValueKey('protection-switch'),
              secondary: SettingsIcon(
                Iconsax.shield_tick,
                color: on ? AppColors.success : scheme.onSurfaceVariant,
              ),
              title: const Text('Always-on protection'),
              subtitle: Text(switch (status) {
                _ when !on =>
                  'Paused. No safety score or danger zone warnings until you turn it on',
                GuardianStatus(running: false, :final blockedReason?) =>
                  blockedReason,
                _ =>
                  'Checks your safety where you are and warns you near danger zones',
              }),
              value: on,
              onChanged: status == null
                  ? null
                  : (value) async {
                      setState(() => _protection = value);
                      try {
                        await widget.device.setProtection(
                          value,
                          scanner: status.scannerEnabled,
                        );
                      } catch (e) {
                        debugPrint('[settings] protection: $e');
                        if (mounted) setState(() => _protection = !value);
                      }
                    },
            ),
            const ShakeSosTile(),
            const AreaAlertsTile(),
            const TravelTipsTile(),
            const MorningBriefTile(),
          ],
        ),
        if (prefs != null) ...[
          SettingsGroup(
            title: 'How often to check',
            trailing: isCustom(prefs)
                ? Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm,
                      vertical: AppSpacing.xxs,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.14),
                      borderRadius: AppRadii.pillAll,
                    ),
                    child: Text(
                      'Custom',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.primary,
                      ),
                    ),
                  )
                : null,
            children: [
              Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<TrackingMode>(
                        segments: [
                          for (final m in TrackingMode.values)
                            ButtonSegment(
                              value: m,
                              // One line at any font size: the label shrinks rather than wraps.
                              label: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(modeLabel(m), maxLines: 1),
                              ),
                            ),
                        ],
                        selected: {prefs.mode},
                        showSelectedIcon: false,
                        onSelectionChanged: (s) => _save(presetFor(s.first)),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    Text(
                      modeHint(prefs.mode),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Theme(
                data: theme.copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  title: const Text('Advanced'),
                  subtitle: const Text(
                    'Fine-tune when the score is checked again',
                  ),
                  childrenPadding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    0,
                    AppSpacing.lg,
                    AppSpacing.md,
                  ),
                  expandedCrossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Check again after moving ${distanceLabel(prefs.distanceMultiplier)}',
                      style: theme.textTheme.titleSmall,
                    ),
                    Slider(
                      key: const ValueKey('distance-slider'),
                      value: prefs.distanceMultiplier.clamp(0.5, 2.0),
                      min: 0.5,
                      max: 2.0,
                      divisions: 6,
                      label: distanceLabel(prefs.distanceMultiplier),
                      onChanged: (v) =>
                          setState(() => _prefs = _with(distance: v)),
                      onChangeEnd: (v) => _save(_with(distance: v)),
                    ),
                    Text(
                      'Check again at least every ${stalenessLabel(prefs.stalenessMultiplier)}',
                      style: theme.textTheme.titleSmall,
                    ),
                    Slider(
                      key: const ValueKey('staleness-slider'),
                      value: prefs.stalenessMultiplier.clamp(0.5, 2.0),
                      min: 0.5,
                      max: 2.0,
                      divisions: 6,
                      label: stalenessLabel(prefs.stalenessMultiplier),
                      onChanged: (v) =>
                          setState(() => _prefs = _with(staleness: v)),
                      onChangeEnd: (v) => _save(_with(staleness: v)),
                    ),
                    Text(
                      'For a low-risk area. Riskier places are checked sooner, and less often while you stay still.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    if (isCustom(prefs))
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: () => _save(presetFor(prefs.mode)),
                          child: Text('Reset to ${modeLabel(prefs.mode)}'),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ],
        const LocationAccuracyGroup(),
      ],
    );
  }
}
