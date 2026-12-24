// lib/features/map/way_bar.dart
//
// The way somebody is on, at the foot of the map: how long still, when they are there, and the one thing to know now (they left the
// way, a risk zone comes, the position is rough). Turns and voice are one tap away in Google Maps.
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/motion.dart';
import '../../utils/app_colors.dart';
import '../near/near.dart' show metresText;
import 'live_way.dart';
import 'route_follower.dart';
import 'trip_lines.dart';
import 'zone_line.dart';

/// "12 min", "1 h 5 min".
String leftText(Duration d) {
  final m = (d.inSeconds / 60).ceil().clamp(1, 100000);
  return m < 60 ? '$m min' : (m % 60 == 0 ? '${m ~/ 60} h' : '${m ~/ 60} h ${m % 60} min');
}

class WayBar extends StatelessWidget {
  const WayBar({
    super.key,
    required this.name,
    required this.state,
    this.ahead,
    this.paused = false,
    this.finding = false,
    required this.onEnd,
    required this.onMaps,
    required this.onNew,
    required this.onResume,
    required this.onPlace,
    this.onZone,
    this.onDone,
  });

  final String name;
  final FollowState state;
  final ZoneAhead? ahead;
  final bool paused, finding;
  final VoidCallback onEnd, onMaps, onNew, onResume, onPlace;
  final VoidCallback? onZone;

  /// They are there and it is a stop of the trip that can be ticked.
  final VoidCallback? onDone;

  /// A zone counts once it is this close, on foot and by car.
  static const nearWalk = 1000.0, nearDrive = 5000.0;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context), walk = state.way.mode == 'WALK';
    final there = state.at == Follow.there, off = state.at == Follow.off && !there;
    final left = state.left, at = left == null ? null : TimeOfDay.fromDateTime(DateTime.now().add(left)).format(context).toLowerCase();
    final (big, small) = there
        ? ('You are there', name)
        : paused
        ? ('Paused', 'To $name, ${metresText(state.metresLeft)} left')
        : off
        ? ('Off this way', 'To $name')
        : (
            left == null ? metresText(state.metresLeft) : leftText(left),
            [metresText(state.metresLeft), if (at != null) 'there at $at'].join('  ·  '),
          );
    final zone = ahead != null && !paused && ahead!.metres <= (walk ? nearWalk : nearDrive) ? ahead : null;
    final color = there ? AppColors.success : (off || paused ? AppColors.warning : MapLines.here);
    final wide = FilledButton.styleFrom(
      minimumSize: const Size.fromHeight(46),
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
      shape: RoundedRectangleBorder(borderRadius: AppRadii.mdAll),
    );
    Widget words(String t) => FittedBox(fit: BoxFit.scaleDown, child: Text(t, maxLines: 1));
    final first = there
        ? (onDone == null
              ? null
              : FilledButton.icon(onPressed: onDone, icon: const Icon(Iconsax.tick_circle, size: 18), label: words('Done'), style: wide))
        : paused
        ? FilledButton.icon(onPressed: onResume, icon: const Icon(Iconsax.play, size: 18), label: words('Carry on'), style: wide)
        : off
        ? FilledButton.icon(
            onPressed: finding ? null : onNew,
            icon: finding
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Iconsax.routing_2, size: 18),
            label: words(finding ? 'Looking' : 'New way'),
            style: wide,
          )
        : null;
    final second = there
        ? FilledButton.tonalIcon(onPressed: onPlace, icon: const Icon(Iconsax.location, size: 18), label: words('See the place'), style: wide)
        : FilledButton.tonalIcon(
            onPressed: onMaps,
            icon: const Icon(Iconsax.export_3, size: 18),
            label: words(first == null ? 'Turns and voice in Google Maps' : 'Google Maps'),
            style: wide,
          );
    return Container(
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.md, AppSpacing.md),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: AppRadii.xlAll,
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.14), blurRadius: 28, offset: const Offset(0, 8))],
      ),
      child: AnimatedSize(
        duration: still ? Duration.zero : AppMotion.medium,
        curve: AppMotion.standard,
        alignment: Alignment.topCenter,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                IconDisc(
                  there
                      ? Iconsax.tick_circle
                      : walk
                      ? Icons.directions_walk_rounded
                      : Iconsax.car,
                  color: color,
                  size: 44,
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Semantics(
                    liveRegion: there || off,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AnimatedSwitcher(
                          duration: still ? Duration.zero : AppMotion.short,
                          layoutBuilder: (now, before) => Stack(alignment: AlignmentDirectional.centerStart, children: [...before, ?now]),
                          child: FittedBox(
                            key: ValueKey(big),
                            fit: BoxFit.scaleDown,
                            child: Text(
                              big,
                              maxLines: 1,
                              style: TextStyle(fontSize: 22, height: 1.2, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
                            ),
                          ),
                        ),
                        Text(
                          small,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13, height: 1.35, color: AppColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                ),
                IconButton.filledTonal(tooltip: 'End', onPressed: onEnd, icon: const Icon(Icons.close_rounded, size: 19)),
              ],
            ),
            if (!there) ...[
              const SizedBox(height: AppSpacing.md),
              Padding(
                padding: const EdgeInsets.only(right: AppSpacing.xs),
                child: ClipRRect(
                  borderRadius: AppRadii.pillAll,
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(end: state.done),
                    duration: still ? Duration.zero : AppMotion.long,
                    curve: AppMotion.standard,
                    builder: (_, v, _) => LinearProgressIndicator(
                      value: v,
                      minHeight: 6,
                      color: color,
                      backgroundColor: color.withValues(alpha: 0.16),
                      semanticsLabel: 'Part of the way done',
                    ),
                  ),
                ),
              ),
            ],
            if (zone != null) ...[
              const SizedBox(height: AppSpacing.md),
              ZoneLine(zone: zone.zone, where: zone.metres < 30 ? 'You are in it' : 'In ${metresText(zone.metres)}', onTap: onZone),
            ] else if (state.rough && !paused && !there) ...[
              const SizedBox(height: AppSpacing.md),
              PointLine(icon: Iconsax.gps_slash, text: 'Your position is only rough just now', color: AppColors.warning),
            ],
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                if (first != null) ...[Expanded(child: first), const SizedBox(width: AppSpacing.sm)],
                Expanded(child: second),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The way they are on while something else is open on the map; a tap brings its bar back.
class WayChip extends StatelessWidget {
  const WayChip({super.key, required this.name, required this.state, required this.onTap, required this.onEnd});

  final String name;
  final FollowState state;
  final VoidCallback onTap, onEnd;

  @override
  Widget build(BuildContext context) {
    final left = switch (state.at) {
      Follow.there => 'You are there',
      Follow.off => 'Off the way',
      Follow.on => state.left == null ? metresText(state.metresLeft) : leftText(state.left!),
    };
    return PressScale(
      child: Material(
        color: AppColors.surface,
        elevation: 3,
        shadowColor: Colors.black26,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.pillAll,
          side: const BorderSide(color: MapLines.here, width: 1.5),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsetsDirectional.only(start: AppSpacing.md),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(state.way.mode == 'WALK' ? Icons.directions_walk_rounded : Iconsax.car, size: 17, color: MapLines.here),
                const SizedBox(width: AppSpacing.sm),
                Flexible(
                  child: Text(
                    '$left  ·  $name',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                  ),
                ),
                IconButton(
                  tooltip: 'End the way',
                  visualDensity: VisualDensity.compact,
                  onPressed: onEnd,
                  icon: Icon(Icons.close_rounded, size: 16, color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
