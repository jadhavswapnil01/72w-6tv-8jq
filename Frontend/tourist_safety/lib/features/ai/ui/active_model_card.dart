import 'package:material_ui/material_ui.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart' show ModelFileType;
import 'package:iconsax/iconsax.dart';

import '../../../app/theme/tokens.dart';
import '../../../utils/app_colors.dart';
import '../engine/active_model.dart';
import '../engine/backend_policy.dart';
import '../models/model_bench.dart';
import '../models/model_entry.dart';
import 'model_hub_logic.dart';

/// The model Saarthi answers with offline: what it is, where it runs, and whether it
/// is in memory.
class ActiveModelCard extends StatelessWidget {
  const ActiveModelCard({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ActiveModelState>(
      valueListenable: ActiveModel.instance.state,
      builder: (context, state, _) {
        final entry = state.entry;
        return Container(
          margin: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.md,
            AppSpacing.lg,
            AppSpacing.sm,
          ),
          padding: const EdgeInsets.all(AppSpacing.lg),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: AppRadii.xlAll,
            border: Border.all(
              color: entry == null
                  ? AppColors.border
                  : AppColors.primary.withValues(alpha: 0.4),
            ),
          ),
          child: entry == null
              ? const _NoModel()
              : _Chosen(entry: entry, state: state),
        );
      },
    );
  }
}

class _NoModel extends StatelessWidget {
  const _NoModel();

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(Iconsax.cpu, color: AppColors.textSecondary),
      const SizedBox(width: AppSpacing.md),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'No model chosen',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: AppSpacing.xxs),
            Text(
              'Download one below. Saarthi answers with it when there is no internet.',
              style: TextStyle(
                fontSize: 13,
                height: 1.35,
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    ],
  );
}

class _Chosen extends StatelessWidget {
  const _Chosen({required this.entry, required this.state});

  final ModelEntry entry;
  final ActiveModelState state;

  @override
  Widget build(BuildContext context) {
    final (statusLabel, statusColor) = switch (state.status) {
      ActiveStatus.ready => ('Ready', AppColors.success),
      ActiveStatus.loading => ('Loading', AppColors.primary),
      ActiveStatus.error => ('Error', AppColors.error),
      ActiveStatus.notLoaded ||
      ActiveStatus.none => ('Not loaded', AppColors.textSecondary),
    };
    final facts = [
      sizeLabel(entry.sizeBytes),
      fileTypeLabel(entry.fileType),
      if (state.status == ActiveStatus.ready) backendLabel(state.backend),
      if (state.contextTokens != null) '${state.contextTokens} tokens',
      if (ModelBench.instance.results.value[entry.variantId] case final b?)
        '${b.tps.toStringAsFixed(1)} tokens/s here',
      for (final cap in ModelCap.values)
        if (entry.caps.contains(cap)) _capName(cap),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Iconsax.cpu_charge,
                size: 20,
                color: AppColors.primary,
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Active model',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  Text(
                    entry.displayName,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm,
                vertical: AppSpacing.xxs,
              ),
              decoration: BoxDecoration(
                color: statusColor.withValues(alpha: 0.12),
                borderRadius: AppRadii.pillAll,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (state.status == ActiveStatus.loading) ...[
                    SizedBox(
                      width: 10,
                      height: 10,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.6,
                        color: statusColor,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                  ],
                  Text(
                    statusLabel,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: statusColor,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        Text(
          facts.join(' · '),
          style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
        ),
        if (state.error != null) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(
            state.error!,
            style: TextStyle(fontSize: 12.5, color: AppColors.error),
          ),
        ],
        if (entry.fileType == ModelFileType.litertlm) ...[
          const SizedBox(height: AppSpacing.sm),
          const _GpuSwitch(),
        ],
        const SizedBox(height: AppSpacing.md),
        Row(
          children: [
            if (state.status == ActiveStatus.ready)
              OutlinedButton.icon(
                onPressed: () => ActiveModel.instance.unload(),
                icon: const Icon(Iconsax.flash_slash, size: 16),
                label: const Text('Free memory'),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  shape: const RoundedRectangleBorder(
                    borderRadius: AppRadii.mdAll,
                  ),
                ),
              )
            else
              FilledButton.icon(
                onPressed: state.status == ActiveStatus.loading
                    ? null
                    : () => _load(context),
                icon: const Icon(Iconsax.flash_1, size: 16),
                label: Text(
                  state.status == ActiveStatus.error ? 'Try again' : 'Load now',
                ),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  shape: const RoundedRectangleBorder(
                    borderRadius: AppRadii.mdAll,
                  ),
                ),
              ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Text(
                state.status == ActiveStatus.ready
                    ? 'In memory, ready to answer.'
                    : 'Loads by itself while you type offline, and leaves the memory soon after the chat.',
                style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
              ),
            ),
          ],
        ),
      ],
    );
  }

  static String _capName(ModelCap cap) => switch (cap) {
    ModelCap.vision => 'Vision',
    ModelCap.audio => 'Audio',
    ModelCap.thinking => 'Thinking',
    ModelCap.tools => 'Tools',
  };

  Future<void> _load(BuildContext context) async {
    try {
      await ActiveModel.instance.load(keep: const Duration(minutes: 5)); // time to go to the chat
    } catch (_) {
      // The card shows the error from the state.
    }
  }
}

class _GpuSwitch extends StatefulWidget {
  const _GpuSwitch();

  @override
  State<_GpuSwitch> createState() => _GpuSwitchState();
}

class _GpuSwitchState extends State<_GpuSwitch> {
  bool _on = false;
  bool _bad = false;

  @override
  void initState() {
    super.initState();
    _read();
  }

  Future<void> _read() async {
    final on = await BackendPolicy.instance.gpuOptIn();
    final bad = (await BackendPolicy.instance.badBackends()).contains('gpu');
    if (mounted) {
      setState(() {
        _on = on;
        _bad = bad;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_bad) {
      return Row(
        children: [
          Expanded(
            child: Text(
              'GPU mode crashed on this phone, so it is off.',
              style: TextStyle(fontSize: 12, color: AppColors.warning),
            ),
          ),
          TextButton(
            onPressed: () async {
              await BackendPolicy.instance.resetBad();
              await _read();
            },
            child: const Text('Reset'),
          ),
        ],
      );
    }
    return SwitchListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      title: const Text(
        'Faster mode (GPU, experimental)',
        style: TextStyle(fontSize: 13),
      ),
      subtitle: Text(
        'Quicker answers on some phones. If it ever crashes, Saarthi turns it off by itself.',
        style: TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
      ),
      value: _on,
      onChanged: (v) async {
        setState(() => _on = v);
        await BackendPolicy.instance.setGpuOptIn(v);
        await ActiveModel.instance
            .unload(); // next answer loads with the new backend
      },
    );
  }
}
