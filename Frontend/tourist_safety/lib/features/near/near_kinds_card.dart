import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/presentation.dart';
import '../../utils/app_colors.dart';
import 'near.dart';

const _groups = [
  ('Help', [NearKind.pharmacy, NearKind.hospital, NearKind.police, NearKind.toilets, NearKind.atm]),
  ('Eat and drink', [NearKind.food, NearKind.veg, NearKind.tea, NearKind.shop]),
  ('Getting around', [NearKind.bus, NearKind.station, NearKind.taxi, NearKind.fuel]),
  ('Stay and see', [NearKind.hotel, NearKind.sight]),
];

/// "Find near here": one tap shows the places of a kind on the map, another takes them away. Null when dismissed.
Future<NearKind?> pickNearKind(BuildContext context, {Set<NearKind> shown = const {}}) =>
    showQuickCard<NearKind>(context, builder: (_) => NearKindsCard(shown: shown));

class NearKindsCard extends StatelessWidget {
  const NearKindsCard({super.key, this.shown = const {}});

  /// Already on the map.
  final Set<NearKind> shown;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text('Find near here', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
      for (final (title, kinds) in _groups) ...[
        const SizedBox(height: AppSpacing.md),
        Text(
          title,
          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.textSecondary),
        ),
        const SizedBox(height: AppSpacing.sm),
        LayoutBuilder(
          builder: (context, box) {
            // Four in a row; three when the letters are large or the phone is narrow.
            final cols = box.maxWidth / MediaQuery.textScalerOf(context).scale(1) < 270 ? 3 : 4;
            final w = (box.maxWidth - AppSpacing.sm * (cols - 1)) / cols;
            return Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final k in kinds)
                  SizedBox(
                    width: w,
                    child: _KindTile(kind: k, on: shown.contains(k)),
                  ),
              ],
            );
          },
        ),
      ],
    ],
  );
}

class _KindTile extends StatelessWidget {
  const _KindTile({required this.kind, required this.on});

  final NearKind kind;
  final bool on;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = kind.color;
    return Semantics(
      button: true,
      selected: on,
      label: on ? '${kind.label}, shown. Tap to hide.' : kind.label,
      excludeSemantics: true,
      child: Material(
        color: on ? c.withValues(alpha: 0.16) : scheme.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.mdAll,
          side: BorderSide(color: on ? c : scheme.outlineVariant.withValues(alpha: 0.5), width: on ? 1.5 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            HapticFeedback.selectionClick();
            Navigator.pop(context, kind);
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.md - 2, horizontal: 4),
            child: Column(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(color: c, shape: BoxShape.circle),
                  child: Icon(on ? Iconsax.tick_circle : kind.icon, size: 18, color: Colors.white),
                ),
                const SizedBox(height: 6),
                Text(
                  kind.short,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A kind that is on the map now: its name opens the list, the cross takes it away; a spinner while it is looked for.
class NearChip extends StatelessWidget {
  NearChip({super.key, required NearKind kind, required this.onClose, this.onTap, this.loading = false, this.count})
    : icon = kind.icon,
      color = kind.color,
      label = kind.label;

  /// Anything else that was asked onto the map, such as the saved places.
  const NearChip.of({super.key, required this.icon, required this.color, required this.label, required this.onClose, this.onTap, this.count})
    : loading = false;

  final IconData icon;
  final Color color;
  final String label;
  final VoidCallback onClose;
  final VoidCallback? onTap;
  final bool loading;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface,
      elevation: 2,
      shape: StadiumBorder(side: BorderSide(color: color.withValues(alpha: 0.5))),
      clipBehavior: Clip.antiAlias,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: InkWell(
              onTap: loading ? null : onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (loading)
                      SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(strokeWidth: 2, color: color),
                      )
                    else
                      Icon(icon, size: 16, color: color),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        count == null ? label : '$label, $count',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Tooltip(
            message: 'Hide',
            child: InkWell(
              onTap: onClose,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 11, 12, 11),
                child: Icon(Icons.close_rounded, size: 16, color: AppColors.textSecondary),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
