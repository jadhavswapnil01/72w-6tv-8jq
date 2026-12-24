import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/places/place_photos.dart' show PhotoPlace;
import '../../core/ui/glance.dart';
import '../../utils/app_colors.dart';
import '../../utils/trip_dates.dart';
import 'google_maps.dart';
import 'spot_photos.dart';
import 'stop_pins.dart';
import 'trip_roads.dart';
import 'zone_line.dart';
import 'zones_v2.dart';

/// How far and how long from where the traveller is to a stop, by car and on foot.
@immutable
class StopWay {
  const StopWay({this.drive, this.walk, this.loading = false, this.noLocation = false, this.crow});

  final RoadLeg? drive;
  final RoadLeg? walk;
  final bool loading;
  final bool noLocation;

  /// "1.2 km north-east": all that is known when the road could not be asked for.
  final String? crow;

  static const StopWay none = StopWay();
}

/// What a place's card on the map stands on: its photos across the top, the rest under them.
class MapCard extends StatelessWidget {
  const MapCard({super.key, required this.photos, required this.child});

  final Widget photos;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.62),
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: AppRadii.xlAll,
      boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.14), blurRadius: 28, offset: const Offset(0, 8))],
    ),
    child: SingleChildScrollView(
      child: Column(mainAxisSize: MainAxisSize.min, children: [photos, child]),
    ),
  );
}

/// The card for one stop of the trip, opened from its number on the map: where it is in the trip, the time and
/// distance to get there from here (by road, drawn on the map as the way to go), the safety there, and the things
/// to do with it. Details beyond a glance sit behind "More".
class StopCard extends StatefulWidget {
  const StopCard({
    super.key,
    required this.index,
    required this.stop,
    this.photos,
    this.placeId,
    required this.dates,
    required this.way,
    required this.mode,
    required this.onMode,
    required this.onClose,
    required this.onEdit,
    required this.onDelete,
    required this.onRefreshScores,
    this.refreshing = false,
    this.back = false,
    this.risk,
    this.onRisk,
  });

  final int index;
  final Map<String, dynamic> stop;

  /// How its photos are found.
  final PhotoPlace? photos;

  /// Its number in our guide.
  final int? placeId;
  final String dates;
  final StopWay way;

  /// DRIVE or WALK: the way drawn on the map.
  final String mode;
  final ValueChanged<String> onMode;
  final VoidCallback onClose;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onRefreshScores;
  final bool refreshing;

  /// Closing goes back to the list it was opened from.
  final bool back;

  /// The strongest zone the way leads through now.
  final ZoneV2? risk;
  final VoidCallback? onRisk;

  @override
  State<StopCard> createState() => _StopCardState();
}

class _StopCardState extends State<StopCard> {
  bool _more = false;

  LatLng? get _at {
    final lat = (widget.stop['latitude'] as num?)?.toDouble();
    final lng = (widget.stop['longitude'] as num?)?.toDouble();
    return lat == null || lng == null ? null : LatLng(lat, lng);
  }

  Future<void> _directions() async {
    final at = _at;
    if (at == null) return;
    await HapticFeedback.selectionClick();
    await openGoogleMaps(at, mode: widget.mode);
  }

  Color _scoreColor(int s) => s >= 85
      ? const Color(0xFF0E9F6E)
      : s >= 70
      ? const Color(0xFFD99A00)
      : s >= 50
      ? const Color(0xFFEA7A12)
      : AppColors.error;

  @override
  Widget build(BuildContext context) {
    final stop = widget.stop;
    final hasDate = stop['date_range_start'] != null;
    final accent = hasDate ? AppColors.primary : AppColors.warning;
    final phase = hasDate ? tripPhaseOf(stop['date_range_start'], stop['date_range_end']) : TripPhase.undated;
    final score = (stop['safety_score'] as num?)?.round();
    final aqi = (stop['current_aqi'] as num?)?.round();
    final temp = (stop['current_temperature'] as num?)?.toDouble();
    final category = stop['safety_category'] as String?;
    final city = stop['city'] as String?;

    return MapCard(
      photos: SpotPhotos(widget.photos, placeId: widget.placeId, wanted: widget.photos != null),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                StopPinIcon(widget.index + 1, side: 52),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${stop['name'] ?? 'Stop'}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 17.5, fontWeight: FontWeight.w800, height: 1.2),
                      ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          if (city != null && city.isNotEmpty)
                            Flexible(
                              child: Text(
                                city,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                              ),
                            ),
                          if (city != null && city.isNotEmpty) const SizedBox(width: 8),
                          _PhaseChip(phase: phase),
                        ],
                      ),
                    ],
                  ),
                ),
                IconButton.filledTonal(
                  tooltip: widget.back ? 'Back to your days' : 'Close',
                  onPressed: widget.onClose,
                  icon: Icon(widget.back ? Icons.arrow_back_rounded : Icons.close_rounded, size: 19),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            WayRow(way: widget.way, mode: widget.mode, onMode: widget.onMode),
            if (widget.risk case final z?) ...[
              const SizedBox(height: AppSpacing.md),
              ZoneLine(zone: z, onTheWay: true, onTap: widget.onRisk),
            ],
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                Expanded(
                  child: _Strip(icon: Iconsax.calendar_1, text: widget.dates, color: accent),
                ),
                if (score != null) ...[
                  const SizedBox(width: AppSpacing.sm),
                  _ScoreChip(score: score, color: _scoreColor(score)),
                ],
              ],
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: _more
                  ? Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.md),
                      child: GlanceGrid([
                        if (score != null)
                          Glance(Iconsax.shield_tick, 'Safety', '${category ?? 'Score'} · $score', color: _scoreColor(score)),
                        if (aqi != null) Glance(Iconsax.wind, 'Air quality', 'AQI $aqi'),
                        if (temp != null) Glance(Iconsax.sun_1, 'Temperature', '${temp.round()} C'),
                        Glance(Iconsax.calendar_1, 'When', widget.dates),
                      ]),
                    )
                  : const SizedBox(width: double.infinity),
            ),
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: FilledButton.icon(
                    onPressed: _at == null ? null : _directions,
                    icon: const Icon(Iconsax.export_3, size: 18),
                    label: const Text('Google Maps'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(46),
                      shape: RoundedRectangleBorder(borderRadius: AppRadii.mdAll),
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                IconButton.outlined(
                  tooltip: _more ? 'Less' : 'More',
                  onPressed: () => setState(() => _more = !_more),
                  icon: AnimatedRotation(
                    turns: _more ? 0.5 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: const Icon(Iconsax.arrow_down_1, size: 18),
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: 'More options',
                  icon: const Icon(Iconsax.more, size: 20),
                  onSelected: (v) => switch (v) {
                    'edit' => widget.onEdit(),
                    'scores' => widget.onRefreshScores(),
                    _ => widget.onDelete(),
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'edit', child: ListTile(leading: Icon(Iconsax.edit_2), title: Text('Edit this stop'), dense: true)),
                    PopupMenuItem(
                      value: 'scores',
                      enabled: !widget.refreshing,
                      child: const ListTile(leading: Icon(Iconsax.refresh), title: Text('Refresh safety scores'), dense: true),
                    ),
                    PopupMenuItem(
                      value: 'delete',
                      child: ListTile(
                        leading: Icon(Iconsax.trash, color: AppColors.error),
                        title: Text('Remove from trip', style: TextStyle(color: AppColors.error)),
                        dense: true,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PhaseChip extends StatelessWidget {
  const _PhaseChip({required this.phase});

  final TripPhase phase;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (phase) {
      TripPhase.current => ('Happening now', const Color(0xFF0E9F6E)),
      TripPhase.upcoming => ('Coming up', AppColors.primary),
      TripPhase.past => ('Visited', AppColors.textSecondary),
      TripPhase.undated => ('No date yet', AppColors.warning),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(AppRadii.pill)),
      child: Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: color)),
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
            child: Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }
}

class _ScoreChip extends StatelessWidget {
  const _ScoreChip({required this.score, required this.color});

  final int score;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: AppRadii.mdAll,
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Iconsax.shield_tick, size: 16, color: color),
          const SizedBox(width: 6),
          Text('$score', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: color)),
        ],
      ),
    );
  }
}

/// Time and distance from here, with the mode that is drawn on the map. Tap a tile to draw that way.
class WayRow extends StatelessWidget {
  const WayRow({super.key, required this.way, required this.mode, required this.onMode});

  final StopWay way;
  final String mode;
  final ValueChanged<String> onMode;

  @override
  Widget build(BuildContext context) {
    if (way.noLocation) {
      return const _Strip(icon: Iconsax.location_slash, text: 'Turn on Location to see the way from here', color: Color(0xFFEA7A12));
    }
    if (way.crow case final far?) {
      return _Strip(icon: Iconsax.cloud_cross, text: 'No connection for the road. It lies $far of you', color: const Color(0xFFEA7A12));
    }
    final chosen = mode == 'WALK' ? way.walk : way.drive;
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
                if (chosen != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6, left: 2),
                    child: Text(
                      'From where you are now',
                      style: TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
                    ),
                  ),
              ],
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
  const _WayTile({
    required this.icon,
    required this.title,
    required this.sub,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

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
