import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:saarthi_core/saarthi_core.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../core/net/small_file.dart';
import '../../core/net/wifi_only.dart';
import '../../utils/app_colors.dart';
import '../ai/reader/phone_reader.dart';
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
              _SmallModel(
                key: const ValueKey('photo-eyes-switch'),
                file: SmallEyes.instance.file,
                icon: Iconsax.gallery_tick,
                title: 'Smarter photo choice',
                does: 'Tells food, forts and tickets apart.',
                comes: 'Loads with your first story.',
                here: 'On this phone. Your photos never leave it',
                bytes: SmallEyes.bytes,
                turn: SmallEyes.instance.turn,
              ),
              const _MessageReader(),
            ],
          ),
        ],
      ],
    );
  }
}

/// A small model that loads by itself: whether it is wanted, and how far it is.
class _SmallModel extends StatefulWidget {
  const _SmallModel({
    super.key,
    required this.file,
    required this.icon,
    required this.title,
    required this.does,
    required this.comes,
    required this.here,
    required this.bytes,
    required this.turn,
  });

  final SmallFile file;
  final IconData icon;

  /// [does]: what it is good for; [comes]: when it loads; [here]: once it is on the phone.
  final String title, does, comes, here;
  final int? bytes;
  final Future<void> Function(bool on) turn;

  @override
  State<_SmallModel> createState() => _SmallModelState();
}

class _SmallModelState extends State<_SmallModel> {
  @override
  void initState() {
    super.initState();
    unawaited(widget.file.known());
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: widget.file.state,
    builder: (context, s, _) {
      final size = widget.bytes == null ? '' : ' ${sizeLabel(widget.bytes!)}';
      return SwitchListTile(
        secondary: SettingsIcon(widget.icon),
        title: Text(widget.title),
        subtitle: Text(switch (s.phase) {
          SmallPhase.off => '${widget.does}$size',
          SmallPhase.absent => '${widget.comes}$size',
          SmallPhase.waiting => WifiOnly.waiting,
          SmallPhase.loading => 'Loading, ${(s.progress * 100).round()}%',
          SmallPhase.ready => widget.here,
          SmallPhase.failed => 'Did not load. It is tried again by itself',
        }),
        value: s.phase != SmallPhase.off,
        onChanged: (on) => unawaited(widget.turn(on)),
      );
    },
  );
}

/// The Reader for messages: only where the server has one for them, or it is on the phone.
class _MessageReader extends StatefulWidget {
  const _MessageReader();

  @override
  State<_MessageReader> createState() => _MessageReaderState();
}

class _MessageReaderState extends State<_MessageReader> {
  late final Future<bool> _there = PhoneReader.instance.offered();

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _there,
    builder: (context, s) => s.data != true
        ? const SizedBox.shrink()
        : _SmallModel(
            key: const ValueKey('phone-reader-switch'),
            file: PhoneReader.instance.file,
            icon: Iconsax.message_question,
            title: 'Understands you offline',
            does: 'Help, trip and safety questions without internet.',
            comes: 'Loads on Wi-Fi when you travel.',
            here: 'On this phone, in every language Saarthi speaks',
            bytes: PhoneReader.instance.bytes,
            turn: PhoneReader.instance.turn,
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
