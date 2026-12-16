// lib/features/ai/ui/offline_setup_sheet.dart
//
// Setting up offline answers: the four tiers side by side, what the chosen one costs on this phone (download size,
// what stays free, how fast it answers), Wi-Fi only, and one button. Offered once after sign-in, and from the
// assistant's menu whenever the traveller wants.
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saarthi_core/saarthi_core.dart';

import '../../../app/routes.dart';
import '../../../app/theme/tokens.dart';
import '../models/model_download_manager.dart';
import '../models/model_entry.dart';
import '../models/model_recommender.dart';
import '../offline_setup.dart';
import 'model_hub_logic.dart' show sizeLabel;
import 'tier_card.dart';

/// Room the phone keeps after a download, so it does not fill up.
const _reserveBytes = 500 * 1000 * 1000;

/// Shows the sheet and does what the traveller chose. With [firstOffer], closing it without
/// downloading counts as "not now" and the offer is not made again.
Future<void> showOfflineSetupSheet(BuildContext context, {bool firstOffer = false}) async {
  final messenger = ScaffoldMessenger.of(context);
  final router = GoRouter.of(context);
  final choice = await showModalBottomSheet<_Choice>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => const _OfflineSetupSheet(),
  );
  if (choice == null) {
    if (firstOffer) await OfflineSetup.instance.decline();
    return;
  }
  final started = await OfflineSetup.instance.start(wifiOnly: choice.wifiOnly, model: choice.model);
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(switch (started) {
          null => 'This phone does not have room for an offline model right now.',
          _ when choice.installed => '${started.displayName} now answers when you are offline.',
          _ when choice.wifiOnly => '${started.displayName} downloads when you are on Wi-Fi.',
          _ => 'Downloading ${started.displayName} in the background.',
        }),
        action: started == null
            ? null
            : SnackBarAction(label: 'View', onPressed: () => router.push(Routes.models)),
      ),
    );
}

class _Choice {
  const _Choice(this.model, this.wifiOnly, this.installed);

  final ModelEntry model;
  final bool wifiOnly;
  final bool installed;
}

class _OfflineSetupSheet extends StatefulWidget {
  const _OfflineSetupSheet();

  @override
  State<_OfflineSetupSheet> createState() => _OfflineSetupSheetState();
}

class _OfflineSetupSheetState extends State<_OfflineSetupSheet> {
  late final Future<({TierPlan plan, DeviceStats stats, bool wifiOnly})> _load = () async {
    final o = await OfflineSetup.instance.options();
    return (plan: o.plan, stats: o.stats, wifiOnly: await OfflineSetup.instance.wifiOnly());
  }();

  ModelTier? _tier;
  bool? _wifiOnly;

  bool _fits(TierPick? p, DeviceStats stats, Set<String> ready) =>
      p != null && (ready.contains(p.entry.variantId) || p.entry.sizeBytes + _reserveBytes <= stats.freeStorageBytes);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return FutureBuilder(
      future: _load,
      builder: (context, snap) {
        final data = snap.data;
        return AnimatedSize(
          duration: AppMotion.medium,
          curve: AppMotion.enter,
          alignment: Alignment.topCenter,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.12), shape: BoxShape.circle),
                      child: Icon(Iconsax.cpu, color: scheme.primary, size: 22),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Answer without internet',
                              style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                          const SizedBox(height: 2),
                          Text(
                            'One model and the guides for your trip, kept on this phone.',
                            style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.lg),
                if (data == null)
                  snap.hasError ? _failed(theme) : _loading(scheme)
                else
                  ..._options(context, data.plan, data.stats, data.wifiOnly),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _loading(ColorScheme scheme) => Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxl),
        child: Column(
          children: [
            const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2.5)),
            const SizedBox(height: AppSpacing.md),
            Text('Checking what this phone can run', style: TextStyle(color: scheme.onSurfaceVariant)),
          ],
        ),
      );

  Widget _failed(ThemeData theme) => Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xl),
        child: Text(
          'Could not read this phone\'s memory and storage. Open On-device AI from the menu to choose a model.',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium,
        ),
      );

  List<Widget> _options(BuildContext context, TierPlan plan, DeviceStats stats, bool savedWifiOnly) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ready = ModelDownloadManager.instance.readyIds;
    final usable = [for (final t in ModelTier.values) if (_fits(plan.pick(t), stats, ready)) t];
    if (usable.isEmpty) {
      return [
        _Note(
          icon: Iconsax.folder_cross,
          color: scheme.error,
          text: 'This phone has ${sizeLabel(stats.freeStorageBytes)} free, which is not enough for an offline model. '
              'Free up some space and try again from the assistant\'s menu.',
        ),
        const SizedBox(height: AppSpacing.lg),
        FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
      ];
    }
    final tier = _tier != null && usable.contains(_tier)
        ? _tier!
        : usable.contains(ModelTier.moderate)
            ? ModelTier.moderate
            : usable.first;
    final pick = plan.pick(tier)!;
    final model = pick.entry;
    final installed = ready.contains(model.variantId);
    final wifiOnly = _wifiOnly ?? (savedWifiOnly || model.sizeBytes > 250 * 1000 * 1000);
    final style = TierStyle.of(tier);
    return [
      TierGrid(
        children: [
          for (final t in ModelTier.values)
            TierCard(
              tier: t,
              selected: t == tier,
              recommended: t == ModelTier.moderate,
              enabled: usable.contains(t),
              caption: switch (plan.pick(t)) {
                null => 'None fits here',
                final p when ready.contains(p.entry.variantId) => 'Installed',
                final p when !usable.contains(t) => '${sizeLabel(p.entry.sizeBytes)}, no room',
                final p => sizeLabel(p.entry.sizeBytes),
              },
              onTap: () => setState(() => _tier = t),
            ),
        ],
      ),
      const SizedBox(height: AppSpacing.md),
      AnimatedSwitcher(
        duration: AppMotion.medium,
        switchInCurve: AppMotion.enter,
        switchOutCurve: AppMotion.exit,
        transitionBuilder: (child, a) => FadeTransition(opacity: a, child: child),
        child: _Detail(
          key: ValueKey(model.variantId),
          model: model,
          color: style.color,
          tagline: tier.tagline,
          installed: installed,
          wordsPerSecond: pick.estTps == null ? null : (pick.estTps! * 0.75).round(),
          freeBytes: stats.freeStorageBytes,
        ),
      ),
      const SizedBox(height: AppSpacing.sm),
      if (!installed)
        SwitchListTile.adaptive(
          contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
          value: wifiOnly,
          onChanged: (v) {
            HapticFeedback.selectionClick();
            setState(() => _wifiOnly = v);
          },
          secondary: Icon(Iconsax.wifi, color: scheme.onSurfaceVariant),
          title: const Text('Only on Wi-Fi'),
          subtitle: Text(wifiOnly ? 'Waits for Wi-Fi, so mobile data is not used' : 'Starts now, on any connection'),
        ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs, vertical: AppSpacing.xs),
        child: Text(
          'It downloads in the background and keeps going after you close the app. '
          'You can change or delete it any time in On-device AI.',
          style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant, height: 1.4),
        ),
      ),
      const SizedBox(height: AppSpacing.md),
      Row(
        children: [
          Expanded(
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: () => Navigator.pop(context),
              child: const Text('Not now'),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            flex: 2,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: () {
                HapticFeedback.lightImpact();
                Navigator.pop(context, _Choice(model, wifiOnly, installed));
              },
              icon: Icon(installed ? Iconsax.tick_circle : Iconsax.document_download, size: 18),
              label: Text(installed ? 'Use this model' : 'Download ${sizeLabel(model.sizeBytes)}'),
            ),
          ),
        ],
      ),
    ];
  }
}

/// The chosen model: its name, the tier's promise, and three facts (speed, size, room left).
class _Detail extends StatelessWidget {
  const _Detail({
    super.key,
    required this.model,
    required this.color,
    required this.tagline,
    required this.installed,
    required this.wordsPerSecond,
    required this.freeBytes,
  });

  final ModelEntry model;
  final Color color;
  final String tagline;
  final bool installed;
  final int? wordsPerSecond;
  final int freeBytes;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final after = installed ? freeBytes : freeBytes - model.sizeBytes;
    final share = installed ? 0.0 : (model.sizeBytes / freeBytes).clamp(0.02, 1.0);
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.07),
        borderRadius: AppRadii.lgAll,
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(model.displayName, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          Text(tagline, style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              _Fact(
                icon: Iconsax.flash_1,
                value: wordsPerSecond == null ? 'Varies' : 'About $wordsPerSecond',
                label: 'words a second',
              ),
              _Fact(
                icon: installed ? Iconsax.tick_circle : Iconsax.document_download,
                value: installed ? 'Installed' : sizeLabel(model.sizeBytes),
                label: installed ? 'nothing to download' : 'one download',
              ),
              _Fact(icon: Iconsax.folder_2, value: sizeLabel(after), label: 'free after'),
            ],
          ),
          if (!installed) ...[
            const SizedBox(height: AppSpacing.md),
            Semantics(
              label: 'Uses ${sizeLabel(model.sizeBytes)} of ${sizeLabel(freeBytes)} free',
              excludeSemantics: true,
              child: ClipRRect(
                borderRadius: AppRadii.pillAll,
                child: SizedBox(
                  height: 6,
                  child: Stack(
                    children: [
                      Container(color: scheme.outlineVariant.withValues(alpha: 0.5)),
                      TweenAnimationBuilder<double>(
                        tween: Tween(end: share),
                        duration: AppMotion.long,
                        curve: AppMotion.enter,
                        builder: (context, v, _) => FractionallySizedBox(
                          widthFactor: v,
                          child: Container(color: color),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Uses ${sizeLabel(model.sizeBytes)} of the ${sizeLabel(freeBytes)} free on this phone',
              style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({required this.icon, required this.value, required this.label});

  final IconData icon;
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: scheme.onSurfaceVariant),
          const SizedBox(height: 4),
          Text(value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
          Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
        ],
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.icon, required this.color, required this.text});

  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.08), borderRadius: AppRadii.lgAll),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color, size: 20),
            const SizedBox(width: AppSpacing.sm),
            Expanded(child: Text(text, style: Theme.of(context).textTheme.bodyMedium)),
          ],
        ),
      );
}
