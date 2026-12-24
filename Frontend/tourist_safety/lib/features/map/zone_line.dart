import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../utils/app_colors.dart';
import 'zone_sheet.dart' show zoneColor;
import 'zones_v2.dart';

/// One risk zone in a line on a card: how strong it is now and why; a tap opens it. [onTheWay]: the way leads through
/// it, the place itself does not lie in it.
class ZoneLine extends StatelessWidget {
  const ZoneLine({super.key, required this.zone, this.onTap, this.onTheWay = false, this.where});

  final ZoneV2 zone;
  final VoidCallback? onTap;
  final bool onTheWay;

  /// "In 600 m", for somebody on their way.
  final String? where;

  @override
  Widget build(BuildContext context) {
    final level = zone.levelAt(DateTime.now());
    final c = zoneColor(level);
    final how = level?.label ?? 'Risk zone';
    return Material(
      color: c.withValues(alpha: 0.1),
      shape: RoundedRectangleBorder(borderRadius: AppRadii.mdAll, side: BorderSide(color: c.withValues(alpha: 0.35))),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 10),
          child: Row(
            children: [
              Icon(onTheWay || where != null ? Iconsax.routing : Iconsax.warning_2, size: 18, color: c),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  where != null || onTheWay ? '${where ?? 'On the way'}, ${how.toLowerCase()}: ${zone.title}' : '$how: ${zone.title}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, height: 1.3, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                ),
              ),
              if (onTap != null) Icon(Iconsax.arrow_right_3, size: 14, color: AppColors.textSecondary),
            ],
          ),
        ),
      ),
    );
  }
}
