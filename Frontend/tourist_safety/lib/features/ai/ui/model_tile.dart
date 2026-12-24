// FULL REPLACEMENT -> lib/features/ai/ui/model_tile.dart
//
// Compact card: 12 px padding, smaller type, one-line header with the action button, and a
// chevron that expands the details (speed, memory, languages, what the model enables in the
// app). `tier` adds the tier pill; `recommended` marks the suggested quantisation of a
// Hugging Face model. Existing callers (`ModelTile(entry:, fitsPhone:)`) keep working.

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart' show ModelFileType;
import 'package:iconsax/iconsax.dart';

import '../../../app/theme/app_theme.dart' show kAppFontFamily;
import '../../../app/theme/tokens.dart';
import '../../../utils/app_colors.dart';
import '../engine/active_model.dart';
import '../models/download_policy.dart';
import '../models/hf_token_store.dart';
import '../models/feature_map.dart';
import '../models/model_bench.dart';
import '../models/model_download_manager.dart';
import '../models/model_entry.dart';
import '../models/model_profile.dart';
import '../models/remote_catalog.dart';
import 'model_hub_logic.dart';

class ModelTile extends StatefulWidget {
  const ModelTile({
    super.key,
    required this.entry,
    this.fitsPhone = true,
    this.tier,
    this.estTps,
    this.recommended = false,
  });

  final ModelEntry entry;

  /// False when the model needs more memory or space than this phone has.
  final bool fitsPhone;
  final ModelTier? tier;

  /// Estimated decode speed from the tier planner (the measured one wins when it exists).
  final double? estTps;

  /// The suggested file of a Hugging Face repo.
  final bool recommended;

  @override
  State<ModelTile> createState() => _ModelTileState();
}

class _ModelTileState extends State<ModelTile> {
  late Stream<ModelDownloadState> _download;
  bool _open = false;

  @override
  void initState() {
    super.initState();
    _download = ModelDownloadManager.instance.watch(widget.entry.variantId);
    HfTokenStore.available.addListener(_tokenChanged);
    unawaited(HfTokenStore.refresh());
  }

  void _tokenChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    HfTokenStore.available.removeListener(_tokenChanged);
    super.dispose();
  }

  @override
  void didUpdateWidget(ModelTile old) {
    super.didUpdateWidget(old);
    if (old.entry.variantId != widget.entry.variantId) {
      _download = ModelDownloadManager.instance.watch(widget.entry.variantId);
    }
  }

  ModelEntry get _entry => widget.entry;
  ModelDownloadManager get _downloads => ModelDownloadManager.instance;

  void _say(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
      );
  }

  Future<void> _act(TileAction action) async {
    try {
      switch (action) {
        case TileAction.download:
          await _downloads.start(_entry);
        case TileAction.pause:
          await _downloads.pause(_entry.variantId);
        case TileAction.resume:
          await _downloads.resume(_entry.variantId);
        case TileAction.retry:
          await _downloads.retry(_entry.variantId);
        case TileAction.use:
          await ActiveModel.instance.select(_entry);
          _say(
            'Saarthi will use ${_entry.displayName} when it answers offline.',
          );
        case TileAction.needsAccess:
          if (await showHfTokenDialog(context)) await _downloads.start(_entry);
        case TileAction.busy || TileAction.active || TileAction.installed:
          break;
      }
    } catch (e) {
      debugPrint('[models] ${action.name} ${_entry.variantId} failed: $e');
      _say('That did not work. Try again.');
    }
  }

  Future<void> _delete() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete ${_entry.displayName}?'),
        content: Text(
          'This frees ${sizeLabel(_entry.sizeBytes)}. You can download it again later.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.error),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (yes != true) return;
    if (ActiveModel.instance.state.value.entry?.variantId == _entry.variantId)
      await ActiveModel.instance.clear();
    await _downloads.remove(_entry);
    await ModelBench.instance.forget(_entry.variantId);
    _say('${_entry.displayName} deleted.');
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ActiveModelState>(
      valueListenable: ActiveModel.instance.state,
      builder: (context, activeState, _) => StreamBuilder<ModelDownloadState>(
        stream: _download,
        initialData: _downloads.current(_entry.variantId),
        builder: (context, snapshot) {
          final download =
              snapshot.data ?? _downloads.current(_entry.variantId);
          final active = activeState.entry?.variantId == _entry.variantId;
          final action = tileAction(
            download,
            active: active,
            gatedWithoutToken: _entry.gated && !HfTokenStore.available.value,
            selectable: !_entry.embedder,
          );
          return _TileBody(
            entry: _entry,
            download: download,
            action: action,
            fitsPhone: widget.fitsPhone,
            tier: widget.tier,
            estTps: widget.estTps,
            recommended: widget.recommended,
            open: _open,
            onToggle: () => setState(() => _open = !_open),
            onAction: () => _act(action),
            onCancel: () => _downloads.cancel(_entry.variantId),
            onDelete: _delete,
          );
        },
      ),
    );
  }
}

class _TileBody extends StatelessWidget {
  const _TileBody({
    required this.entry,
    required this.download,
    required this.action,
    required this.fitsPhone,
    required this.tier,
    required this.estTps,
    required this.recommended,
    required this.open,
    required this.onToggle,
    required this.onAction,
    required this.onCancel,
    required this.onDelete,
  });

  final ModelEntry entry;
  final ModelDownloadState download;
  final TileAction action;
  final bool fitsPhone;
  final ModelTier? tier;
  final double? estTps;
  final bool recommended;
  final bool open;
  final VoidCallback onToggle;
  final VoidCallback onAction;
  final VoidCallback onCancel;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final line = downloadLine(download);
    final failed = download.phase == DownloadPhase.failed;
    final showProgress =
        download.active || download.phase == DownloadPhase.paused;
    final ready = download.phase == DownloadPhase.ready;
    final compact = line.isEmpty && !showProgress;
    final build =
        entry.variantId.startsWith('${entry.id}/') &&
            entry.fileType != ModelFileType.gguf
        ? entry.variantId.substring(entry.id.length + 1)
        : null;
    final caps = [
      for (final cap in ModelCap.values)
        if (entry.caps.contains(cap)) cap,
    ];

    // The whole card opens and closes its details (the buttons inside keep their own taps).
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Material(
        color: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.lgAll,
          side: BorderSide(
            color: action == TileAction.active
                ? AppColors.primary
                : AppColors.border,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onToggle,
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
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        ready ? Iconsax.cpu_charge : Iconsax.cpu,
                        size: 16,
                        color: AppColors.primary,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (tier != null || recommended)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 2),
                              child: _Pill(
                                recommended && tier == null
                                    ? 'Recommended'
                                    : tier!.label,
                              ),
                            ),
                          Text(
                            entry.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          Text(
                            [
                              sizeLabel(entry.sizeBytes),
                              fileTypeLabel(entry.fileType),
                              ?build,
                            ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (compact)
                      _ActionButton(action: action, onPressed: onAction),
                    if (ready && action != TileAction.busy)
                      IconButton(
                        tooltip: 'Delete',
                        visualDensity: VisualDensity.compact,
                        onPressed: onDelete,
                        icon: Icon(
                          Iconsax.trash,
                          size: 18,
                          color: AppColors.textSecondary,
                        ),
                      )
                    else if (showProgress)
                      IconButton(
                        tooltip: 'Cancel download',
                        visualDensity: VisualDensity.compact,
                        onPressed: action == TileAction.busy ? null : onCancel,
                        icon: Icon(
                          Iconsax.close_circle,
                          size: 18,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    IconButton(
                      tooltip: open ? 'Hide details' : 'Show details',
                      visualDensity: VisualDensity.compact,
                      onPressed: onToggle,
                      icon: Icon(
                        open ? Iconsax.arrow_up_2 : Iconsax.arrow_down_1,
                        size: 16,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
                if (caps.isNotEmpty && !open)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.xs),
                    child: Text(
                      [for (final c in caps) _capName(c)].join(' · '),
                      style: TextStyle(
                        fontSize: 11,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                if (!fitsPhone && !ready)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.xs),
                    child: Text(
                      'May not run on this phone: it needs more memory or space than is free.',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: AppColors.warning,
                      ),
                    ),
                  ),
                if (action == TileAction.needsAccess)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.xs),
                    child: Text(
                      'Needs a free Hugging Face token. Tap Add token to continue.',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                if (showProgress) ...[
                  const SizedBox(height: AppSpacing.sm),
                  ClipRRect(
                    borderRadius: AppRadii.pillAll,
                    child: LinearProgressIndicator(
                      value:
                          download.phase == DownloadPhase.queued ||
                              download.phase == DownloadPhase.waitingForNetwork
                          ? null
                          : download.progress,
                      minHeight: 3,
                      backgroundColor: AppColors.border,
                    ),
                  ),
                ],
                if (!compact)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.xs),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            line,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: failed
                                  ? AppColors.error
                                  : AppColors.textSecondary,
                            ),
                          ),
                        ),
                        _ActionButton(action: action, onPressed: onAction),
                      ],
                    ),
                  ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: open
                      ? _Details(entry: entry, estTps: estTps)
                      : const SizedBox(width: double.infinity),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _capName(ModelCap cap) => switch (cap) {
    ModelCap.vision => 'Vision',
    ModelCap.audio => 'Audio',
    ModelCap.thinking => 'Thinking',
    ModelCap.tools => 'Tools',
  };
}

class _Details extends StatelessWidget {
  const _Details({required this.entry, required this.estTps});

  final ModelEntry entry;
  final double? estTps;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<TierOverrides>(
      valueListenable: RemoteCatalog.instance.current,
      builder: (context, rules, _) => ValueListenableBuilder<Map<String, BenchResult>>(
        valueListenable: ModelBench.instance.results,
        builder: (context, bench, _) {
          final p = profileOf(entry, rules);
          final measured = bench[entry.variantId];
          final facts = <String>[
            if (measured != null)
              'Measured here: ${measured.tps.toStringAsFixed(1)} tokens/s, first word in ${measured.ttftSeconds.toStringAsFixed(1)} s (${measured.backend.toUpperCase()})'
            else if (estTps != null)
              'Estimated speed: about ${estTps!.toStringAsFixed(0)} tokens/s on this phone',
            'Memory while running: about ${sizeLabel(ramBytesFor(entry, p))}',
            if (p.contextMax != null) 'Context up to ${p.contextMax} tokens',
            'Hindi: ${hindiLabel(p)}',
            if (entry.meta['license'] case final String l when l.isNotEmpty)
              'Licence: $l',
            if (entry.gated) 'Needs the licence accepted on Hugging Face',
            if (p.note != null) p.note!,
          ];
          final features = featuresFor(entry, rules);
          final small = TextStyle(
            fontSize: 11.5,
            height: 1.35,
            color: AppColors.textSecondary,
          );
          return Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Divider(height: 1, color: AppColors.border),
                const SizedBox(height: AppSpacing.sm),
                for (final f in facts)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(f, style: small),
                  ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  'What it does in Saarthi',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                for (final f in features)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          f.live ? Iconsax.tick_circle : Iconsax.clock,
                          size: 14,
                          color: f.live
                              ? AppColors.success
                              : AppColors.textSecondary,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(
                                  text: f.live ? f.label : '${f.label} (soon)',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: f.live
                                        ? AppColors.textPrimary
                                        : AppColors.textSecondary,
                                  ),
                                ),
                                TextSpan(text: ' - ${f.detail}', style: small),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
    decoration: BoxDecoration(
      color: AppColors.primary.withValues(alpha: 0.12),
      borderRadius: AppRadii.pillAll,
    ),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 10.5,
        fontWeight: FontWeight.w700,
        color: AppColors.primary,
      ),
    ),
  );
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({required this.action, required this.onPressed});

  final TileAction action;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final (label, icon) = switch (action) {
      TileAction.download => ('Download', Iconsax.import),
      TileAction.pause => ('Pause', Iconsax.pause),
      TileAction.resume => ('Resume', Iconsax.play),
      TileAction.retry => ('Try again', Iconsax.refresh),
      TileAction.use => ('Use', Iconsax.tick_circle),
      TileAction.active => ('In use', Iconsax.tick_circle),
      TileAction.installed => ('Installed', Iconsax.tick_circle),
      TileAction.busy => ('Working', Iconsax.timer_1),
      TileAction.needsAccess => ('Add token', Iconsax.lock),
    };
    final enabled = switch (action) {
      TileAction.busy || TileAction.active || TileAction.installed => false,
      _ => true,
    };
    final primary =
        action == TileAction.download ||
        action == TileAction.use ||
        action == TileAction.retry;
    final style = (primary ? FilledButton.styleFrom : OutlinedButton.styleFrom)(
      visualDensity: VisualDensity.compact,
      minimumSize: const Size(0, 32),
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
      textStyle: const TextStyle(fontFamily: kAppFontFamily, fontSize: 12.5, fontWeight: FontWeight.w600),
      shape: const RoundedRectangleBorder(borderRadius: AppRadii.mdAll),
    );
    final child = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14),
        const SizedBox(width: AppSpacing.xs),
        Text(label),
      ],
    );
    return primary
        ? FilledButton(
            onPressed: enabled ? onPressed : null,
            style: style,
            child: child,
          )
        : OutlinedButton(
            onPressed: enabled ? onPressed : null,
            style: style,
            child: child,
          );
  }
}

/// A tile-shaped placeholder for skeletons.
class ModelTileSkeleton extends StatelessWidget {
  const ModelTileSkeleton({super.key});

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: AppSpacing.sm),
    padding: const EdgeInsets.all(AppSpacing.md),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: AppRadii.lgAll,
      border: Border.all(color: AppColors.border),
    ),
    child: const Row(
      children: [
        CircleAvatar(radius: 16),
        SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Model name placeholder'),
              SizedBox(height: 2),
              Text('345 MB · LiteRT-LM · build'),
            ],
          ),
        ),
      ],
    ),
  );
}
