import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:iconsax/iconsax.dart';

import '../../app/theme/tokens.dart';
import '../../utils/app_colors.dart';
import '../../widgets/loading_skeleton.dart';
import 'score_factors.dart';

/// The server's lines without the symbols it starts some with ("✅ Location appears safe").
final _lead = RegExp(r'^[^\p{L}\p{N}]+', unicode: true);
String _plain(Object? x) => '$x'.replaceFirst(_lead, '').trim();
String _key(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
List<String> _lines(Object? v) => [
      for (final x in (v as List?) ?? const [])
        if (_plain(x) case final line when line.isNotEmpty) line,
    ];

/// A factor's colour: green when it helps, amber to watch, red when it hurts.
Color factorColor(FactorLevel level, ColorScheme scheme) => switch (level) {
      FactorLevel.good => AppColors.success,
      FactorLevel.info => scheme.primary,
      FactorLevel.watch => AppColors.warning,
      FactorLevel.bad => AppColors.error,
    };

/// One reason behind a score, as a line with a dot in its factor's colour.
class ScoreReason extends StatelessWidget {
  const ScoreReason({super.key, required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 7),
              child: Container(width: 6, height: 6, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(child: Text(text, style: Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.4))),
          ],
        ),
      );
}

/// The closed card's reasons: one tile per factor, its state in a word ("Zones · Clear").
class FactorTiles extends StatelessWidget {
  const FactorTiles({super.key, required this.factors});

  final List<ScoreFactor> factors;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) {
          const gap = AppSpacing.sm;
          const minTile = 76.0;
          var cols = math.max(1, math.min(math.min(3, factors.length), ((box.maxWidth + gap) / (minTile + gap)).floor()));
          if (factors.length == 4 && cols == 3) cols = 2; // 2 + 2, not 3 + 1
          final width = (box.maxWidth - gap * (cols - 1)) / cols;
          return Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [for (final f in factors) SizedBox(width: width, child: _Tile(factor: f))],
          );
        },
      );
}

class _Tile extends StatelessWidget {
  const _Tile({required this.factor});

  final ScoreFactor factor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = factorColor(factor.level, scheme);
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          factor.status,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelLarge?.copyWith(color: color, fontWeight: FontWeight.w800, height: 1.15),
        ),
        Text(
          factor.kind.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
        ),
      ],
    );
    return Semantics(
      label: '${factor.kind.label}: ${factor.status}',
      excludeSemantics: true,
      child: Container(
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.10),
          borderRadius: AppRadii.mdAll,
          border: Border.all(color: color.withValues(alpha: 0.16)),
        ),
        // Side by side when there is room (two or three tiles), stacked when narrow.
        child: LayoutBuilder(
          builder: (context, box) => box.maxWidth >= 120
              ? Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm + 2, vertical: AppSpacing.sm + 2),
                  child: Row(
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(color: color.withValues(alpha: 0.14), shape: BoxShape.circle),
                        child: Icon(factor.kind.icon, size: 16, color: color),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(child: words),
                    ],
                  ),
                )
              : Padding(
                  padding: const EdgeInsets.fromLTRB(AppSpacing.sm + 2, AppSpacing.sm + 2, AppSpacing.xs, AppSpacing.sm),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(factor.kind.icon, size: 18, color: color),
                      const SizedBox(height: AppSpacing.xs + 2),
                      words,
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}

/// The opened card: each tile written out as a section, the server's own lines joining the
/// section they belong to as they arrive, then its advice.
class ScoreDetailsPanel extends StatelessWidget {
  const ScoreDetailsPanel({
    super.key,
    required this.reasons,
    required this.details,
    required this.onRetry,
    required this.footnote,
  });

  /// The reasons the score came with.
  final List<String> reasons;
  final Future<Map<String, dynamic>>? details;
  final VoidCallback onRetry;

  /// How the score was made ("Scored online for where you are").
  final String footnote;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // The server's lines arrive without a jump.
        AnimatedSize(
          duration: AppMotion.medium,
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: FutureBuilder<Map<String, dynamic>>(
            future: details,
            builder: (context, snap) {
              final done = snap.connectionState == ConnectionState.done;
              final d = done && !snap.hasError ? (snap.data ?? const {}) : const <String, dynamic>{};
              final rawHealth = _lines(d['health_reasons']);
              final factors = scoreFactors(
                reasons,
                zoneLines: _lines(d['geofence_reasons']),
                healthLines: rawHealth,
              );
              final hasHealth = factors.any((f) => f.kind == FactorKind.health);
              final seen = {for (final f in factors) ...f.lines.map(_key)};
              final advice = [
                for (final a in _lines(d['overall_recommendations']))
                  if (seen.add(_key(a))) a,
              ];
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final f in factors) _Section.of(context, f),
                  // Loaded and the server found nothing about health here.
                  if (done && !snap.hasError && !hasHealth)
                    _Section.of(
                      context,
                      const ScoreFactor(
                        kind: FactorKind.health,
                        level: FactorLevel.good,
                        status: 'Good',
                        lines: ['No health concerns found for this area.'],
                      ),
                    ),
                  if (!done)
                    const _Loading()
                  else if (snap.hasError)
                    _Failed(onRetry: onRetry)
                  else if (advice.isNotEmpty)
                    _Section(
                      title: 'What to do',
                      icon: Iconsax.lamp_on,
                      color: scheme.primary,
                      items: advice,
                    ),
                ],
              );
            },
          ),
        ),
        Row(
          children: [
            Icon(Iconsax.info_circle, size: 14, color: scheme.onSurfaceVariant),
            const SizedBox(width: AppSpacing.xs),
            Expanded(
              child: Text(footnote, style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
            ),
          ],
        ),
      ],
    );
  }
}

/// The advice while the server is asked.
class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) => LoadingSkeleton(
        child: _Section(
          title: 'What to do',
          icon: Iconsax.lamp_on,
          color: Theme.of(context).colorScheme.primary,
          items: const ['A line about what to do around here', 'Another line on staying safe nearby'],
        ),
      );
}

class _Failed extends StatelessWidget {
  const _Failed({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Row(
        children: [
          Icon(Iconsax.cloud_cross, size: 22, color: scheme.onSurfaceVariant),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Could not load the details', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                Text(
                  'The score itself is current. Check your connection.',
                  style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          TextButton(onPressed: onRetry, child: const Text('Try again')),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.icon, required this.color, required this.items, this.status});

  /// A factor written out: its tile's icon, name and word, then its reasons.
  factory _Section.of(BuildContext context, ScoreFactor f) => _Section(
        title: f.kind.label,
        icon: f.kind.icon,
        color: factorColor(f.level, Theme.of(context).colorScheme),
        status: f.status,
        items: f.lines.isEmpty && f.kind == FactorKind.zones ? const ['No reported danger zones near you.'] : f.lines,
      );

  final String title;
  final IconData icon;
  final Color color;
  final String? status;
  final List<String> items;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: AppRadii.smAll),
                child: Icon(icon, size: 16, color: color),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              ),
              if (status case final s?)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: 2),
                  decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: AppRadii.pillAll),
                  child: Text(
                    s,
                    style: theme.textTheme.labelSmall?.copyWith(color: color, fontWeight: FontWeight.w800),
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Padding(
            padding: const EdgeInsets.only(left: 30 + AppSpacing.sm),
            child: Column(children: [for (final item in items) ScoreReason(text: item, color: color)]),
          ),
        ],
      ),
    );
  }
}
