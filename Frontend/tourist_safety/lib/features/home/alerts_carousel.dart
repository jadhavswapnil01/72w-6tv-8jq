import 'package:material_ui/material_ui.dart';
import 'package:iconsax/iconsax.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/peek_pager.dart';
import 'alert_style.dart';
import 'home_alerts.dart';

/// Home's live alerts: one 92 dp card each, the next one looking in from the side; a tap opens the alert.
class AlertsCarousel extends StatelessWidget {
  const AlertsCarousel({super.key, required this.alerts, required this.onOpen});

  /// Null while loading.
  final List<HomeAlert>? alerts;
  final ValueChanged<String> onOpen;

  static const cardHeight = 92.0;

  @override
  Widget build(BuildContext context) {
    final alerts = this.alerts;
    if (alerts == null) return const _Loading(key: ValueKey('alerts-loading'));
    if (alerts.isEmpty) return const _AllClear();
    return PeekPager(
      count: alerts.length,
      height: cardHeight,
      itemBuilder: (context, i) => _AlertCard(alert: alerts[i], onTap: () => onOpen(alerts[i].id)),
    );
  }
}

class _AlertCard extends StatelessWidget {
  const _AlertCard({required this.alert, required this.onTap});

  final HomeAlert alert;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = alert.level.color(scheme);
    return Material(
      color: scheme.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.lgAll,
        side: BorderSide(color: color.withValues(alpha: 0.35)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.md),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: color.withValues(alpha: 0.15), shape: BoxShape.circle),
                child: Icon(alert.level.icon, color: color, size: 22),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(alert.level.label,
                            style: theme.textTheme.labelSmall?.copyWith(color: color, fontWeight: FontWeight.w700)),
                        if (alert.fromAuthority) ...[
                          const SizedBox(width: AppSpacing.sm),
                          Text('Authority',
                              style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(alert.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                    if (alert.summary.isNotEmpty)
                      Text(alert.summary,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                  ],
                ),
              ),
              Icon(Iconsax.arrow_right_3, size: 18, color: scheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

class _AllClear extends StatelessWidget {
  const _AllClear();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      height: AlertsCarousel.cardHeight,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: AppRadii.lgAll,
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          Icon(Iconsax.shield_tick, color: scheme.primary, size: 26),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('No alerts near you right now',
                    style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text('Warnings from local authorities and reported danger zones show up here.',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Loading extends StatelessWidget {
  const _Loading({super.key});

  @override
  Widget build(BuildContext context) => Container(
        height: AlertsCarousel.cardHeight,
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainer,
          borderRadius: AppRadii.lgAll,
        ),
      );
}
