// lib/features/map/way_row.dart
//
// The way from where the traveller is to a place, on its card: how long and how far, by car and on foot.
import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../utils/app_colors.dart';
import 'live_way.dart';
import 'trip_roads.dart';

/// How far and how long from where the traveller is to a stop, by car and on foot.
@immutable
class StopWay {
  const StopWay({this.drive, this.walk, this.loading = false, this.noLocation = false, this.crow, this.choices = const {}});

  final RoadLeg? drive;
  final RoadLeg? walk;
  final bool loading;
  final bool noLocation;

  /// "1.2 km north-east": all that is known when the road could not be asked for.
  final String? crow;

  /// By mode, the safest first; only once they were asked for.
  final Map<String, List<WayChoice>> choices;

  static const StopWay none = StopWay();

  /// The way that is drawn for a mode.
  RoadLeg? leg(String mode) => mode == 'WALK' ? walk : drive;

  /// With [chosen] as the way for a mode, and what else there is.
  StopWay taking(String mode, RoadLeg chosen, [List<WayChoice>? all]) =>
      StopWay(drive: mode == 'WALK' ? drive : chosen, walk: mode == 'WALK' ? chosen : walk, choices: {...choices, mode: ?all});
}

/// Time and distance from here, with the mode that is drawn on the map. Tap a tile to draw that way.
class WayRow extends StatelessWidget {
  const WayRow({super.key, required this.way, required this.mode, required this.onMode, this.onChoice});

  final StopWay way;
  final String mode;
  final ValueChanged<String> onMode;
  final ValueChanged<WayChoice>? onChoice;

  @override
  Widget build(BuildContext context) {
    if (way.noLocation) {
      return const _Strip(icon: Iconsax.location_slash, text: 'Turn on Location to see the way from here', color: Color(0xFFEA7A12));
    }
    if (way.crow case final far?) {
      return _Strip(icon: Iconsax.cloud_cross, text: 'No connection for the road. It lies $far of you', color: const Color(0xFFEA7A12));
    }
    final chosen = way.leg(mode), choices = way.choices[mode] ?? const <WayChoice>[];
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      child: way.loading && way.drive == null && way.walk == null
          ? const _WayLoading(key: ValueKey('loading'))
          : Column(
              key: const ValueKey('ready'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _WayTile(
                        icon: Iconsax.car,
                        title: way.drive?.timeText ?? 'No road',
                        sub: way.drive?.distanceText ?? 'by car',
                        selected: mode == 'DRIVE',
                        enabled: way.drive != null,
                        onTap: () => onMode('DRIVE'),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: _WayTile(
                        icon: Icons.directions_walk_rounded,
                        title: way.walk?.timeText ?? 'Too far',
                        sub: way.walk?.distanceText ?? 'on foot',
                        selected: mode == 'WALK',
                        enabled: way.walk != null,
                        onTap: () => onMode('WALK'),
                      ),
                    ),
                  ],
                ),
                if (choices.length > 1 && onChoice != null)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.sm),
                    child: Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: AppSpacing.sm,
                      children: [for (final c in choices) _ChoicePill(c, selected: identical(c.leg, chosen), onTap: () => onChoice!(c))],
                    ),
                  )
                else if (chosen != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6, left: 2),
                    child: Text('From where you are now', style: TextStyle(fontSize: 11.5, color: AppColors.textSecondary)),
                  ),
              ],
            ),
    );
  }
}

/// "Safest, 18 min": one of the ways there.
class _ChoicePill extends StatelessWidget {
  const _ChoicePill(this.choice, {required this.selected, required this.onTap});

  final WayChoice choice;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const blue = Color(0xFF1A73E8);
    final (icon, color) = switch (choice.worst) {
      null => (Iconsax.shield_tick, AppColors.successText),
      'caution' => (Iconsax.info_circle, AppColors.warningText),
      _ => (Iconsax.warning_2, AppColors.errorText),
    };
    return Semantics(
      button: true,
      selected: selected,
      label:
          '${choice.label}, ${choice.leg.timeText ?? choice.leg.distanceText}, ${choice.worst == null ? 'no risk zone' : 'leads through a zone: ${choice.worst}'}',
      excludeSemantics: true,
      child: Material(
        color: selected ? blue.withValues(alpha: 0.1) : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.pillAll,
          side: BorderSide(color: selected ? blue : AppColors.border, width: selected ? 1.5 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 16, color: color),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    '${choice.label}  ·  ${choice.leg.timeText ?? choice.leg.distanceText}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _WayLoading extends StatelessWidget {
  const _WayLoading({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      height: 62,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: scheme.surfaceContainer, borderRadius: AppRadii.mdAll),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
          SizedBox(width: 10),
          Text('Finding the way from here', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}

class _WayTile extends StatelessWidget {
  const _WayTile({required this.icon, required this.title, required this.sub, required this.selected, required this.enabled, required this.onTap});

  final IconData icon;
  final String title;
  final String sub;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const blue = Color(0xFF1A73E8);
    final c = selected && enabled ? blue : scheme.onSurfaceVariant;
    return Semantics(
      button: true,
      selected: selected,
      label: '$title, $sub',
      child: InkWell(
        borderRadius: AppRadii.mdAll,
        onTap: enabled ? onTap : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: AppRadii.mdAll,
            color: selected && enabled ? blue.withValues(alpha: 0.1) : scheme.surfaceContainer,
            border: Border.all(color: selected && enabled ? blue : scheme.outlineVariant.withValues(alpha: 0.5), width: selected ? 1.5 : 1),
          ),
          child: Row(
            children: [
              Icon(icon, size: 20, color: enabled ? c : scheme.outline),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: enabled ? c : scheme.outline),
                    ),
                    Text(sub, style: TextStyle(fontSize: 11.5, color: AppColors.textSecondary)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Strip extends StatelessWidget {
  const _Strip({required this.icon, required this.text, required this.color});

  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.07),
        borderRadius: AppRadii.mdAll,
        border: Border.all(color: color.withValues(alpha: 0.14)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}
