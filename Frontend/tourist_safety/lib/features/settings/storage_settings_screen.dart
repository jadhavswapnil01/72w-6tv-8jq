import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:saarthi_core/saarthi_core.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../core/net/wifi_only.dart';
import '../../utils/app_colors.dart';
import '../ai/ui/model_hub_logic.dart' show sizeLabel;
import '../flex/small_eyes.dart';
import 'settings_device.dart';
import 'settings_page.dart';
import 'storage_usage.dart';

/// Settings > Storage & data: what Saarthi keeps on the phone, clearing the cache, and downloads on Wi-Fi only.
class StorageSettingsScreen extends StatefulWidget {
  const StorageSettingsScreen({
    super.key,
    this.device = const PhoneSettingsDevice(),
    this.onOpen,
  });

  final SettingsDevice device;
  final ValueChanged<String>? onOpen;

  @override
  State<StorageSettingsScreen> createState() => _StorageSettingsScreenState();
}

class _StorageSettingsScreenState extends State<StorageSettingsScreen> {
  StorageReport? _report;
  DeviceStats? _stats;
  bool? _wifiOnly;
  bool _clearing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final d = widget.device;
    try {
      final report = await d.storage();
      if (mounted) setState(() => _report = report);
    } catch (e) {
      debugPrint('[storage] measure: $e');
      if (mounted) setState(() => _report = const StorageReport([]));
    }
    try {
      final stats = await d.deviceStats();
      final wifiOnly = await d.wifiOnlyDownloads();
      if (mounted) {
        setState(() {
          _stats = stats;
          _wifiOnly = wifiOnly;
        });
      }
    } catch (e) {
      debugPrint('[storage] device: $e');
    }
  }

  Future<void> _clear() async {
    setState(() => _clearing = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final freed = await widget.device.clearCache();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            freed > 0 ? 'Freed ${sizeLabel(freed)}' : 'Nothing to clear',
          ),
        ),
      );
    } catch (e) {
      debugPrint('[storage] clear: $e');
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not clear the cache. Try again.')),
      );
    }
    await _load();
    if (mounted) setState(() => _clearing = false);
  }

  void _open(String route) =>
      widget.onOpen != null ? widget.onOpen!(route) : context.push(route);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final report = _report;
    final stats = _stats;
    final colors = [
      scheme.primary,
      AppColors.warning,
      scheme.tertiary,
      AppColors.success,
      scheme.secondary,
      scheme.outline,
    ];

    return SettingsPage(
      title: 'Storage & data',
      children: [
        if (report == null)
          const Padding(
            padding: EdgeInsets.all(AppSpacing.xxl),
            child: Center(child: CircularProgressIndicator()),
          )
        else ...[
          SettingsGroup(
            children: [
              Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Used by Saarthi',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    Text(
                      sizeLabel(report.total),
                      style: theme.textTheme.headlineMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    ClipRRect(
                      borderRadius: AppRadii.pillAll,
                      child: SizedBox(
                        height: 10,
                        child: Row(
                          children: [
                            for (final (i, part) in report.parts.indexed)
                              if (part.bytes > 0)
                                Expanded(
                                  key: ValueKey('storage-bar-${part.id}'),
                                  flex: (part.bytes * 1000 ~/ report.total)
                                      .clamp(1, 1000),
                                  child: ColoredBox(
                                    color: colors[i % colors.length],
                                    child: const SizedBox.expand(),
                                  ),
                                ),
                            if (report.total == 0)
                              Expanded(
                                child: ColoredBox(
                                  color: scheme.surfaceContainerHighest,
                                  child: const SizedBox.expand(),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    if (stats != null) ...[
                      const SizedBox(height: AppSpacing.sm),
                      Text(
                        '${sizeLabel(stats.freeStorageBytes)} free of ${sizeLabel(stats.totalStorageBytes)} on this phone',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          SettingsGroup(
            title: 'What is stored',
            children: [
              for (final (i, part) in report.parts.indexed)
                ListTile(
                  leading: Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                      color: colors[i % colors.length],
                      shape: BoxShape.circle,
                    ),
                  ),
                  minLeadingWidth: 12,
                  title: Text(part.label),
                  subtitle: switch (part.id) {
                    'assistant' => Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Downloaded models and their speed-up files',
                        ),
                        _RowAction(
                          child: TextButton(
                            onPressed: () => _open(Routes.models),
                            child: const Text('Manage models'),
                          ),
                        ),
                      ],
                    ),
                    'guides' => const Text(
                      'Safety information for offline answers',
                    ),
                    'cache' => Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Temporary files. Safe to clear'),
                        _RowAction(
                          flush: false,
                          child: FilledButton.tonal(
                            onPressed: _clearing || part.bytes == 0
                                ? null
                                : _clear,
                            child: const Text('Clear cache'),
                          ),
                        ),
                      ],
                    ),
                    _ => null,
                  },
                  trailing: Text(
                    sizeLabel(part.bytes),
                    style: theme.textTheme.titleSmall,
                  ),
                ),
            ],
          ),
          SettingsGroup(
            title: 'Downloads',
            children: [
              SwitchListTile(
                key: const ValueKey('wifi-only-switch'),
                secondary: const SettingsIcon(Iconsax.wifi),
                title: const Text('Download on Wi-Fi only'),
                subtitle: Text(
                  stats?.dataSaver == true
                      ? 'Data Saver is on for this phone, so offline models already wait for Wi-Fi.'
                      : 'Offline models, guides, pictures and app updates',
                ),
                value: _wifiOnly ?? false,
                onChanged: _wifiOnly == null
                    ? null
                    : (on) async {
                        setState(() => _wifiOnly = on);
                        await widget.device.setWifiOnlyDownloads(on);
                      },
              ),
              const _PhotoEyes(),
            ],
          ),
        ],
      ],
    );
  }
}

/// The small model that knows a dish from a fort: whether it is wanted, and how far it is.
class _PhotoEyes extends StatefulWidget {
  const _PhotoEyes();

  @override
  State<_PhotoEyes> createState() => _PhotoEyesState();
}

class _PhotoEyesState extends State<_PhotoEyes> {
  @override
  void initState() {
    super.initState();
    unawaited(SmallEyes.instance.known());
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: SmallEyes.instance.state,
    builder: (context, s, _) => SwitchListTile(
      key: const ValueKey('photo-eyes-switch'),
      secondary: const SettingsIcon(Iconsax.gallery_tick),
      title: const Text('Smarter photo choice'),
      subtitle: Text(switch (s.phase) {
        EyesPhase.off =>
          'Tells food, forts and tickets apart. ${sizeLabel(SmallEyes.bytes)}',
        EyesPhase.absent =>
          'Loads with your first story. ${sizeLabel(SmallEyes.bytes)}',
        EyesPhase.waiting => WifiOnly.waiting,
        EyesPhase.loading => 'Loading, ${(s.progress * 100).round()}%',
        EyesPhase.ready => 'On this phone. Your photos never leave it',
        EyesPhase.failed =>
          'Did not load. It is tried again with your next story',
      }),
      value: s.phase != EyesPhase.off,
      onChanged: (on) => unawaited(SmallEyes.instance.turn(on)),
    ),
  );
}

/// A button under a row's description. [flush]: a text button's label lines up with the text above.
class _RowAction extends StatelessWidget {
  const _RowAction({required this.child, this.flush = true});

  final Widget child;
  final bool flush;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.xs),
    child: flush
        ? Transform.translate(
            offset: const Offset(-AppSpacing.md, 0),
            child: child,
          )
        : child,
  );
}
