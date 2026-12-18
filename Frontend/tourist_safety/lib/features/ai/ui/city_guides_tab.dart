import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:skeletonizer/skeletonizer.dart';

import '../../../app/routes.dart';
import '../../../app/theme/tokens.dart';
import '../../../core/notifications/app_event.dart';
import '../../../core/notifications/app_events.dart';
import '../../../core/push/push_channels.dart';
import '../../../utils/app_colors.dart';
import '../rag/city_guides.dart';
import '../../../core/net/restore_hub.dart';
import '../rag/city_guides_service.dart';
import '../rag/guide_matcher.dart';
import 'model_hub_logic.dart';

/// City guides for offline answers, and the embedder that searches them by meaning.
class CityGuidesTab extends StatefulWidget {
  const CityGuidesTab({super.key, required this.stats});

  final DeviceStats? stats;

  @override
  State<CityGuidesTab> createState() => _CityGuidesTabState();
}

class _CityGuidesTabState extends State<CityGuidesTab>
    with AutomaticKeepAliveClientMixin, OnNetworkRestored<CityGuidesTab> {
  @override
  void onNetworkRestored() => _reload();
  final _guides = CityGuidesService.instance;
  late Future<List<GuideInfo>> _available = _guides.available();
  late Future<List<GuideSuggestion>> _suggested = _loadSuggested();

  Future<List<GuideSuggestion>> _loadSuggested() async {
    try {
      final available = await _available;
      return GuideMatcher.suggest(
        _guides,
        available,
        await GuideCandidates.gather(),
      );
    } catch (_) {
      return const [];
    }
  }

  @override
  bool get wantKeepAlive => true;

  void _reload() => setState(() {
    _available = _guides.available();
    _suggested = _loadSuggested();
  });

  Future<void> _download(GuideInfo g) async {
    try {
      await _guides.download(g);
      unawaited(
        AppEvents.instance.emit(
          AppEvent(
            id: 'guide-${g.city}',
            kind: AppEventKind.download,
            severity: AppEventSeverity.success,
            title: 'Guide for ${g.city} is ready',
            body: 'Saarthi can use it without internet.',
            channelId: PushChannels.downloads,
            route: Routes.models,
          ),
        ),
      );
    } on GuideException catch (e) {
      unawaited(
        AppEvents.instance.emit(
          AppEvent(
            id: 'guide-${g.city}',
            kind: AppEventKind.download,
            severity: AppEventSeverity.warning,
            title: 'Guide for ${g.city} did not download',
            body: e.message,
            channelId: PushChannels.downloads,
            route: Routes.models,
          ),
        ),
      );
    }
  }

  Future<void> _delete(String city) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete the $city guide?'),
        content: const Text(
          'Offline answers will no longer use it. You can download it again later.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (yes == true) await _guides.remove(city);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.md,
        AppSpacing.lg,
        AppSpacing.xxxl,
      ),
      children: [
        Text(
          'With no internet, Saarthi answers travel questions from these guides. Nothing is prepared on your phone: a guide is ready as soon as it downloads.',
          style: TextStyle(
            fontSize: 12.5,
            height: 1.4,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        Card(
          margin: const EdgeInsets.only(bottom: AppSpacing.md),
          child: ListTile(
            leading: Icon(Iconsax.book_1, color: AppColors.primary),
            title: const Text('Read the city guides'),
            subtitle: const Text(
              'Places, food, safety, and the nearest hospitals, police and ATMs, without internet.',
            ),
            trailing: const Icon(Iconsax.arrow_right_3, size: 18),
            onTap: () => context.push(Routes.cityGuides),
          ),
        ),
        _Heading('Guides'),
        ValueListenableBuilder<Map<String, GuideState>>(
          valueListenable: _guides.states,
          builder: (context, states, _) => FutureBuilder<List<GuideInfo>>(
            future: _available,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return Skeletonizer(
                  child: Column(
                    children: [
                      for (var i = 0; i < 2; i++) const _GuideRowSkeleton(),
                    ],
                  ),
                );
              }
              final server = snapshot.data ?? const <GuideInfo>[];
              final byCity = {for (final g in server) g.city: g};
              final cities = {...byCity.keys, ...states.keys}.toList()..sort();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FutureBuilder<List<GuideSuggestion>>(
                    future: _suggested,
                    builder: (context, sug) {
                      final list = [
                        for (final s in sug.data ?? const <GuideSuggestion>[])
                          if (!states.containsKey(s.info.city)) s,
                      ];
                      if (list.isEmpty) return const SizedBox.shrink();
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _Heading('Suggested for you'),
                          for (final s in list)
                            _GuideRow(
                              city: s.info.city,
                              info: s.info,
                              state: null,
                              reason: s.reason,
                              onDownload: () => _download(s.info),
                              onDelete: () {},
                            ),
                          const SizedBox(height: AppSpacing.md),
                          _Heading('All guides'),
                        ],
                      );
                    },
                  ),
                  if (snapshot.hasError)
                    _Notice(
                      text: states.isEmpty
                          ? 'Could not load the list of guides. Check the connection.'
                          : 'Showing the guides on this phone. Connect to see others.',
                      onRetry: _reload,
                    ),
                  if (cities.isEmpty && !snapshot.hasError)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: AppSpacing.lg,
                      ),
                      child: Text(
                        'No city guides yet.',
                        style: TextStyle(color: AppColors.textSecondary),
                      ),
                    ),
                  for (final city in cities)
                    _GuideRow(
                      city: city,
                      info: byCity[city],
                      state: states[city],
                      onDownload: byCity[city] == null
                          ? null
                          : () => _download(byCity[city]!),
                      onDelete: () => _delete(city),
                      onCancel: () => _guides.cancelIndexing(city),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.xs),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w700,
        color: AppColors.textPrimary,
      ),
    ),
  );
}

class _Notice extends StatelessWidget {
  const _Notice({required this.text, required this.onRetry});

  final String text;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.sm),
    child: Row(
      children: [
        Expanded(
          child: Text(
            text,
            style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
          ),
        ),
        TextButton(onPressed: onRetry, child: const Text('Try again')),
      ],
    ),
  );
}

class _GuideRow extends StatefulWidget {
  const _GuideRow({
    required this.city,
    required this.info,
    required this.state,
    required this.onDownload,
    required this.onDelete,
    this.reason,
    this.onCancel,
  });

  final String city;
  final GuideInfo? info;
  final GuideState? state;
  final VoidCallback? onDownload;
  final VoidCallback onDelete;
  final String? reason;
  final VoidCallback? onCancel;

  @override
  State<_GuideRow> createState() => _GuideRowState();
}

class _GuideRowState extends State<_GuideRow> {
  bool _open = false;

  /// What a guide covers, drawn as small pictures (the same for every city).
  static const _covers = [
    (Iconsax.location, 'Places'),
    (Iconsax.reserve, 'Food'),
    (Iconsax.bus, 'Getting around'),
    (Iconsax.shield_tick, 'Safety'),
    (Iconsax.call, 'Emergency'),
  ];

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    final info = widget.info;
    final onPhone = s != null && s.usable;
    final newer = onPhone && info != null && info.version > s.version;
    final busy = s?.status == GuideStatus.downloading;
    final status = switch (s?.status) {
      null => info == null ? '' : sizeLabel(info.sizeBytes),
      GuideStatus.downloading => 'Downloading',
      GuideStatus.failed => s!.error ?? 'Did not download',
      _ => '${s!.passages} entries · ready offline',
    };
    final line = newer
        ? '$status · update available'
        : (widget.reason == null
              ? status
              : [widget.reason!, if (status.isNotEmpty) status].join(' · '));
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Material(
        color: AppColors.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.lgAll,
          side: BorderSide(
            color: onPhone
                ? AppColors.primary.withValues(alpha: 0.4)
                : AppColors.border,
          ),
        ),
        child: InkWell(
          onTap: () => setState(() => _open = !_open),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.sm,
              AppSpacing.sm,
              AppSpacing.sm,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color:
                            (onPhone
                                    ? AppColors.primary
                                    : AppColors.textSecondary)
                                .withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        Iconsax.book_1,
                        size: 18,
                        color: onPhone
                            ? AppColors.primary
                            : AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.city,
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          if (line.isNotEmpty)
                            Text(
                              line,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: s?.status == GuideStatus.failed
                                    ? AppColors.error
                                    : AppColors.textSecondary,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (busy)
                      const Padding(
                        padding: EdgeInsets.only(right: AppSpacing.md),
                        child: SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    else if (!onPhone || newer)
                      FilledButton(
                        onPressed: widget.onDownload,
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          minimumSize: const Size(0, 36),
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.md,
                          ),
                          shape: const RoundedRectangleBorder(
                            borderRadius: AppRadii.mdAll,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              s?.status == GuideStatus.failed
                                  ? Iconsax.refresh
                                  : Iconsax.import,
                              size: 15,
                            ),
                            const SizedBox(width: AppSpacing.xs),
                            Text(
                              newer
                                  ? 'Update'
                                  : (s?.status == GuideStatus.failed
                                        ? 'Retry'
                                        : 'Get'),
                            ),
                          ],
                        ),
                      ),
                    AnimatedRotation(
                      turns: _open ? 0.5 : 0,
                      duration: const Duration(milliseconds: 200),
                      child: Padding(
                        padding: const EdgeInsets.all(AppSpacing.sm),
                        child: Icon(
                          Iconsax.arrow_down_1,
                          size: 16,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: !_open
                      ? const SizedBox(width: double.infinity)
                      : Padding(
                          padding: const EdgeInsets.only(
                            top: AppSpacing.sm,
                            right: AppSpacing.sm,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if ((info?.description ?? '').isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(
                                    bottom: AppSpacing.sm,
                                  ),
                                  child: Text(
                                    info!.description!,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      height: 1.4,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ),
                              Wrap(
                                spacing: AppSpacing.sm,
                                runSpacing: AppSpacing.sm,
                                children: [
                                  for (final (icon, label) in _covers)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: AppSpacing.sm,
                                        vertical: 6,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppColors.primary.withValues(
                                          alpha: 0.08,
                                        ),
                                        borderRadius: AppRadii.pillAll,
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            icon,
                                            size: 14,
                                            color: AppColors.primary,
                                          ),
                                          const SizedBox(width: 6),
                                          Text(
                                            label,
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              color: AppColors.textPrimary,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                              if (onPhone && !busy)
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: TextButton.icon(
                                    onPressed: widget.onDelete,
                                    icon: Icon(
                                      Iconsax.trash,
                                      size: 16,
                                      color: AppColors.textSecondary,
                                    ),
                                    label: Text(
                                      'Delete guide',
                                      style: TextStyle(
                                        color: AppColors.textSecondary,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GuideRowSkeleton extends StatelessWidget {
  const _GuideRowSkeleton();

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: AppSpacing.sm),
    padding: const EdgeInsets.all(AppSpacing.lg),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: AppRadii.lgAll,
    ),
    child: const Row(
      children: [
        Icon(Iconsax.book_1),
        SizedBox(width: AppSpacing.md),
        Expanded(child: Text('City name\n115 KB')),
      ],
    ),
  );
}
