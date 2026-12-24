import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../utils/app_colors.dart';
import '../ai/assistant/chat_cards.dart' show cardIcon;
import 'city_pack.dart';

Color essentialsColor(String key) => switch (key) {
  'best_time' => AppColors.warning,
  'money' => AppColors.success,
  'phone' => AppColors.info,
  'health' => const Color(0xFFE11D48),
  'rules' => const Color(0xFF7C3AED),
  _ => AppColors.primary,
};

/// The city's essentials as a row of tiles (when to go, money, phone, health, rules and permits),
/// each with its headline value; a tap opens the whole card. Nothing shows for a pack without them.
class EssentialsRow extends StatelessWidget {
  const EssentialsRow({super.key, required this.pack});

  final CityPack pack;

  @override
  Widget build(BuildContext context) {
    final groups = pack.essentials;
    if (groups.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Essentials', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: AppSpacing.sm),
          SizedBox(
            height: 54 + MediaQuery.textScalerOf(context).scale(50),
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              itemCount: groups.length,
              separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.sm),
              itemBuilder: (context, i) => _Tile(group: groups[i], onTap: () => showEssentials(context, groups[i])),
            ),
          ),
        ],
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({required this.group, required this.onTap});

  final EssentialsGroup group;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = essentialsColor(group.key);
    final lead = group.tiles.firstOrNull;
    final preview = lead != null ? '${lead.label}: ${lead.value}' : group.points.first.text;
    return Semantics(
      button: true,
      label: '${group.title}: $preview',
      excludeSemantics: true,
      child: SizedBox(
        width: 140,
        child: Material(
          color: scheme.surfaceContainer,
          shape: RoundedRectangleBorder(
            borderRadius: AppRadii.lgAll,
            side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  IconDisc(cardIcon(group.icon), color: color, size: 30),
                  const Spacer(),
                  Text(
                    group.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
                  ),
                  Text(
                    preview,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, height: 1.2),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One essentials card in full: the values as tiles, then the key points; official rules first,
/// marked, with a link to where to apply.
Future<void> showEssentials(BuildContext context, EssentialsGroup g) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (context) => DraggableScrollableSheet(
    expand: false,
    initialChildSize: 0.6,
    minChildSize: 0.35,
    maxChildSize: 0.92,
    builder: (context, scroll) => ListView(
      controller: scroll,
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.xl),
      children: [
        Row(
          children: [
            IconDisc(cardIcon(g.icon), color: essentialsColor(g.key), size: 40),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Text(g.title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.lg),
        if (g.tiles.isNotEmpty) ...[
          GlanceGrid([for (final t in g.tiles) Glance(cardIcon(t.icon), t.label, t.value)]),
          const SizedBox(height: AppSpacing.lg),
        ],
        for (final p in g.points)
          if (p.official) _Official(point: p) else PointLine(icon: cardIcon(p.icon), text: p.text, maxLines: 3),
      ],
    ),
  ),
);

class _Official extends StatelessWidget {
  const _Official({required this.point});

  final EssentialPoint point;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final url = point.url;
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.06),
        borderRadius: AppRadii.mdAll,
        border: Border.all(color: scheme.primary.withValues(alpha: 0.25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(cardIcon(point.icon), size: 20, color: scheme.primary),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(point.text, style: const TextStyle(fontSize: 13.5, height: 1.35, fontWeight: FontWeight.w600)),
                if (url != null)
                  TextButton.icon(
                    style: TextButton.styleFrom(padding: EdgeInsets.zero, visualDensity: VisualDensity.compact),
                    onPressed: () => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
                    icon: const Icon(Iconsax.export_3, size: 14),
                    label: Text(point.source ?? 'Official site'),
                  ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.12), borderRadius: AppRadii.smAll),
            child: Text(
              'Official',
              style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: scheme.primary),
            ),
          ),
        ],
      ),
    );
  }
}
