import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:iconsax/iconsax.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../utils/app_colors.dart';
import '../../widgets/loading_skeleton.dart';
import '../guardian/score_presentation.dart';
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
          child: Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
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
        children: [
          for (final f in factors)
            SizedBox(
              width: width,
              child: _Tile(factor: f),
            ),
        ],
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
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.sm + 2,
                    AppSpacing.sm + 2,
                    AppSpacing.xs,
                    AppSpacing.sm,
                  ),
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
                laterLine: d['later'] is String ? d['later'] as String : null,
                weatherLines: _lines(d['weather_reasons']),
                healthLines: rawHealth,
              );
              final outlook = HourScore.list(d['outlook']);
              final here = hereGlances(d['environment']);
              final hasHealth = factors.any((f) => f.kind == FactorKind.health);
              final seen = {for (final f in factors) ...f.lines.map(_key)};
              final advice = [
                for (final a in _lines(d['overall_recommendations']))
                  if (seen.add(_key(a))) a,
              ];
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final f in factors)
                    _Section.of(
                      context,
                      f,
                      below: f.kind == FactorKind.later && outlook.isNotEmpty
                          ? OutlookStrip(hours: outlook, titled: false)
                          : null,
                    ),
                  // No drop coming: the hours still show, as their own section ("Steady" when flat).
                  if (outlook.isNotEmpty && !factors.any((f) => f.kind == FactorKind.later)) ...[
                    OutlookStrip(hours: outlook),
                    const SizedBox(height: AppSpacing.lg),
                  ],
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
                  if (here.isNotEmpty) ...[GlanceGrid(here), const SizedBox(height: AppSpacing.lg)],
                  if (!done)
                    const _Loading()
                  else if (snap.hasError)
                    _Failed(onRetry: onRetry)
                  else if (advice.isNotEmpty)
                    _Section(title: 'What to do', icon: Iconsax.lamp_on, color: scheme.primary, items: advice),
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
                Text(
                  'Could not load the details',
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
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
  const _Section({
    required this.title,
    required this.icon,
    required this.color,
    required this.items,
    this.status,
    this.below,
  });

  /// A factor written out: its tile's icon, name and word, then its reasons.
  factory _Section.of(BuildContext context, ScoreFactor f, {Widget? below}) => _Section(
    below: below,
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

  /// Drawn under the lines (the hour bars under "Next hours").
  final Widget? below;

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
            child: Column(
              children: [for (final item in items) ScoreReason(text: item, color: color)],
            ),
          ),
          if (below case final w?) ...[const SizedBox(height: AppSpacing.md), w],
        ],
      ),
    );
  }
}

/// One hour ahead: when, the score then, and why it moves (a zone's level or the weather).
@immutable
class HourScore {
  const HourScore({required this.label, required this.score, this.zoneLevel, this.weather});

  final String label;
  final int score;
  final String? zoneLevel;
  final String? weather;

  static List<HourScore> list(Object? raw) => [
    for (final h in (raw as List?) ?? const [])
      if (h is Map && h['score'] is num && h['label'] is String)
        HourScore(
          label: h['label'] as String,
          score: (h['score'] as num).round().clamp(0, 100),
          zoneLevel: (h['zone'] as Map?)?['level'] as String?,
          weather: h['weather'] as String?,
        ),
  ];
}

/// The next six hours as bars: the score each hour, coloured like the ring, with the hour under it.
/// An hour at least 5 points worse than the one before is marked with a small icon (a zone or the weather).
class OutlookStrip extends StatelessWidget {
  const OutlookStrip({super.key, required this.hours, this.titled = true});

  final List<HourScore> hours;

  /// With its own "Next hours" header; false inside the section that already has one.
  final bool titled;

  static const _barMax = 44.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final steady = hours.every((h) => (h.score - hours.first.score).abs() < 5);
    return Semantics(
      label: 'Next hours: ${hours.map((h) => '${h.label} ${h.score}').join(', ')}',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (titled)
            Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.12),
                    borderRadius: AppRadii.smAll,
                  ),
                  child: Icon(Iconsax.clock, size: 16, color: scheme.primary),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text('Next hours', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                ),
                if (steady)
                  Text(
                    'Steady',
                    style: theme.textTheme.labelSmall?.copyWith(color: AppColors.success, fontWeight: FontWeight.w800),
                  ),
              ],
            ),
          if (titled) const SizedBox(height: AppSpacing.sm),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final (i, h) in hours.indexed)
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        height: 16,
                        child: i > 0 && hours[i - 1].score - h.score >= 5
                            ? Icon(
                                h.weather != null && h.zoneLevel == null ? Iconsax.cloud_lightning : Iconsax.danger,
                                size: 13,
                                color: riskColor(h.score),
                              )
                            : null,
                      ),
                      Text(
                        '${h.score}',
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: riskTextColor(h.score),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Container(
                        width: 14,
                        height: math.max(4, _barMax * h.score / 100),
                        decoration: BoxDecoration(
                          color: riskColor(h.score).withValues(alpha: 0.85),
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        h.label,
                        maxLines: 1,
                        style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// "Right here" as number tiles: temperature, air, height. Only what the server sent.
List<Glance> hereGlances(Object? raw) {
  if (raw is! Map) return const [];
  final out = <Glance>[];
  final temp = raw['temp_c'];
  final feels = raw['feels_c'];
  if (temp is num) {
    final f = feels is num && (feels - temp).abs() >= 2 ? ', feels ${feels.round()}°C' : '';
    final c = raw['conditions'] is String ? '\n${raw['conditions']}' : '';
    out.add(Glance(Iconsax.cloud_sunny, 'Weather', '${temp.round()}°C$f$c'));
  }
  final aqi = raw['aqi'];
  if (aqi is num) {
    final cat = raw['aqi_category'] is String
        ? (raw['aqi_category'] as String).replaceAll(RegExp(r'\s*air quality\s*', caseSensitive: false), '').trim()
        : '';
    final bad = aqi > 200;
    out.add(
      Glance(
        Iconsax.wind,
        'Air',
        'AQI ${aqi.round()}${cat.isEmpty ? '' : '\n$cat'}',
        color: bad ? AppColors.error : (aqi > 100 ? AppColors.warning : null),
      ),
    );
  }
  final alt = raw['altitude_m'];
  if (alt is num && alt >= 300) {
    final m = alt.round();
    final text = m >= 1000 ? '${m ~/ 1000},${(m % 1000).toString().padLeft(3, '0')} m' : '$m m';
    out.add(Glance(Iconsax.triangle, 'Height', m >= 2000 ? '$text\nTake climbs slowly' : text));
  }
  return out;
}
