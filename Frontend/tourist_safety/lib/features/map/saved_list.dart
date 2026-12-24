// lib/features/map/saved_list.dart
//
// The saved places by town: a tap opens one on the map, "Show all on the map" puts all of them there.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/location/geo.dart' show distanceM;
import '../../core/ui/glance.dart';
import '../../core/ui/motion.dart';
import '../../utils/app_colors.dart';
import '../guide/guide_sheets.dart' show placeIcon;
import '../near/near.dart';
import 'saved_places.dart';

/// Pops with a [SavedPlace] to open, or true to show all of them.
class SavedList extends StatefulWidget {
  const SavedList({super.key, this.here});

  /// Where the traveller is: the nearest town stands first.
  final LatLng? here;

  @override
  State<SavedList> createState() => _SavedListState();
}

class _SavedListState extends State<SavedList> {
  /// Taken away while the list is open: the row stays with an Undo, nothing jumps under the finger.
  final _gone = <String>{};
  late final List<(String, List<SavedPlace>)> _towns;

  double? _far(SavedPlace p) => switch (widget.here) {
    final h? => distanceM(h.latitude, h.longitude, p.lat, p.lng),
    null => null,
  };

  @override
  void initState() {
    super.initState();
    final by = <String, List<SavedPlace>>{};
    for (final p in SavedPlaces.instance.all.value) {
      by.putIfAbsent(p.city ?? 'Other places', () => []).add(p);
    }
    double nearest(List<SavedPlace> l) => l.map((p) => _far(p) ?? 0).reduce((a, b) => a < b ? a : b);
    _towns = [for (final e in by.entries) (e.key, e.value)];
    if (widget.here != null) _towns.sort((a, b) => nearest(a.$2).compareTo(nearest(b.$2)));
  }

  void _drop(SavedPlace p) {
    HapticFeedback.lightImpact();
    setState(() => _gone.add(p.key));
    unawaited(SavedPlaces.instance.drop(p.key));
  }

  void _back(SavedPlace p) {
    HapticFeedback.selectionClick();
    setState(() => _gone.remove(p.key));
    unawaited(SavedPlaces.instance.save(p));
  }

  @override
  Widget build(BuildContext context) {
    final left = [for (final (_, l) in _towns) ...l].where((p) => !_gone.contains(p.key)).length;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.xs),
            child: Text('Saved places', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
          ),
          if (_towns.isEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.sm),
              child: PointLine(icon: Icons.bookmark_border_rounded, text: 'Tap a place on the map, then its bookmark, and it waits here for you'),
            )
          else ...[
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                children: [
                  for (final (town, places) in _towns) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.xs),
                      child: Text(
                        town,
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.textSecondary),
                      ),
                    ),
                    for (final p in places) _row(p),
                  ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.lg),
              child: FilledButton.icon(
                onPressed: left == 0 ? null : () => Navigator.pop(context, true),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(46),
                  shape: RoundedRectangleBorder(borderRadius: AppRadii.mdAll),
                ),
                icon: const Icon(Icons.map_outlined, size: 18),
                label: const Text('Show all on the map'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _row(SavedPlace p) {
    final gone = _gone.contains(p.key), far = _far(p);
    return SavedRow(
      place: p,
      note: gone ? 'Removed' : (far == null ? null : '${metresText(far)} away'),
      faded: gone,
      onTap: gone ? null : () => Navigator.pop(context, p),
      trailing: SwapFade(
        child: gone
            ? TextButton(key: const ValueKey('undo'), onPressed: () => _back(p), child: const Text('Undo'))
            : IconButton(
                key: const ValueKey('drop'),
                tooltip: 'Remove ${p.name}',
                onPressed: () => _drop(p),
                icon: Icon(Icons.bookmark_rounded, size: 21, color: AppColors.primary),
              ),
      ),
    );
  }
}

/// One saved place: its sign, its name, how far or where.
class SavedRow extends StatelessWidget {
  const SavedRow({super.key, required this.place, this.note, this.faded = false, this.onTap, this.trailing});

  final SavedPlace place;
  final String? note;
  final bool faded;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final kind = NearKind.of(place.kind);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 6, AppSpacing.sm, 6),
        child: Row(
          children: [
            IconDisc(kind?.icon ?? placeIcon(place.kind ?? ''), color: kind?.color, size: 36),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: AnimatedOpacity(
                opacity: faded ? 0.5 : 1,
                duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.short,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      place.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                    ),
                    if (note case final n?) Text(n, style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                  ],
                ),
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    );
  }
}
