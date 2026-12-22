// lib/features/ai/ui/tier_card.dart
//
// The four model tiers, drawn the same way wherever they are chosen (the On-device AI page and the offline
// setup sheet): a colour and icon of their own, how fast and how good on two small meters, and the size.
import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:tourist_safety/core/ui/flush_icon.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/tokens.dart';
import '../models/model_profile.dart';

class TierStyle {
  const TierStyle(this.icon, this.color, this.speed, this.quality, this.short);

  final IconData icon;
  final Color color;

  /// 1..4 on the meters.
  final int speed;
  final int quality;

  /// One line for a card.
  final String short;

  static TierStyle of(ModelTier t) => switch (t) {
        ModelTier.fastest => const TierStyle(Iconsax.flash_1, Color(0xFFF59E0B), 4, 1, 'Quick, short answers'),
        ModelTier.moderate => const TierStyle(Iconsax.speedometer, Color(0xFF10B981), 3, 2, 'Best balance here'),
        ModelTier.accurate => const TierStyle(Iconsax.verify, Color(0xFF3B82F6), 2, 3, 'Better answers, slower'),
        ModelTier.best => const TierStyle(Iconsax.crown_1, Color(0xFF8B5CF6), 1, 4, 'Strongest this phone runs'),
      };
}

/// Four short bars, [value] of them lit.
class TierMeter extends StatelessWidget {
  const TierMeter({super.key, required this.label, required this.value, required this.color});

  final String label;
  final int value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: '$label $value of 4',
      excludeSemantics: true,
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.fade,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
          const SizedBox(width: 4),
          for (var i = 0; i < 4; i++)
            Container(
              width: 9,
              height: 6,
              margin: const EdgeInsets.only(right: 2),
              decoration: BoxDecoration(
                color: i < value ? color : scheme.outlineVariant.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
        ],
      ),
    );
  }
}

/// A selectable tier: icon and name, the meters, and what it costs on this phone.
class TierCard extends StatelessWidget {
  const TierCard({
    super.key,
    required this.tier,
    required this.selected,
    required this.onTap,
    this.caption,
    this.recommended = false,
    this.enabled = true,
  });

  final ModelTier tier;
  final bool selected;
  final VoidCallback onTap;

  /// The size (or "Installed", or why it is not offered).
  final String? caption;
  final bool recommended;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final style = TierStyle.of(tier);
    final c = enabled ? style.color : scheme.onSurfaceVariant;
    return Semantics(
      button: true,
      selected: selected,
      enabled: enabled,
      label: '${tier.label}. ${style.short}.${caption == null ? '' : ' $caption.'}${recommended ? ' Recommended.' : ''}',
      excludeSemantics: true,
      // Four cards side by side: past 1.2x the words would break mid-word.
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.2,
        child: AnimatedContainer(
        duration: AppMotion.medium,
        curve: AppMotion.standard,
        decoration: BoxDecoration(
          color: selected ? Color.alphaBlend(c.withValues(alpha: 0.12), scheme.surface) : scheme.surface,
          borderRadius: AppRadii.lgAll,
          border: Border.all(color: selected ? c : scheme.outlineVariant, width: selected ? 2 : 1),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: AppRadii.lgAll,
            onTap: enabled
                ? () {
                    HapticFeedback.selectionClick();
                    onTap();
                  }
                : null,
            child: Opacity(
              opacity: enabled ? 1 : 0.55,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.sm, AppSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(color: c.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(9)),
                          child: Icon(style.icon, size: 16, color: c),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: Text(
                            tier.label,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700, height: 1.15),
                          ),
                        ),
                        AnimatedSwitcher(
                          duration: AppMotion.short,
                          transitionBuilder: (child, a) => ScaleTransition(scale: a, child: child),
                          child: selected
                              ? FlushIcon(Iconsax.tick_circle5, key: const ValueKey('on'), size: 18, color: c)
                              : const SizedBox(key: ValueKey('off'), width: 18),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    TierMeter(label: 'Speed', value: style.speed, color: c),
                    const SizedBox(height: 4),
                    TierMeter(label: 'Quality', value: style.quality, color: c),
                    const SizedBox(height: AppSpacing.sm),
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            caption ?? style.short,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (recommended) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(color: c, borderRadius: AppRadii.pillAll),
                            child: Text(
                              'Pick',
                              style: theme.textTheme.labelSmall?.copyWith(color: Colors.white, fontWeight: FontWeight.w800),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
      ),
    );
  }
}

/// Two by two: the four tiers side by side, so they compare at a glance.
class TierGrid extends StatelessWidget {
  const TierGrid({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i += 2) {
      rows.add(IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: children[i]),
            const SizedBox(width: AppSpacing.sm),
            Expanded(child: i + 1 < children.length ? children[i + 1] : const SizedBox()),
          ],
        ),
      ));
      if (i + 2 < children.length) rows.add(const SizedBox(height: AppSpacing.sm));
    }
    return Column(children: rows);
  }
}
