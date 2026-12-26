// lib/features/trips/memories_tab.dart
//
// What is behind them on this trip: each day with pictures of the places they were at, at the real times where Saarthi knows them.
import 'dart:async';

import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/places/free_picture.dart';
import '../../core/places/place_photos.dart' show PhotoPlace;
import '../../core/ui/glance.dart';
import '../../core/ui/motion.dart';
import '../../core/ui/place_picture.dart';
import '../../utils/app_colors.dart';
import '../flex/flex_doors.dart';
import '../flex/maker_scope.dart';
import '../guide/guide_sheets.dart' show CategoryBand;
import '../guide/sight_pictures.dart';
import 'day_line.dart';
import 'plan_row.dart';
import 'trip_next_up.dart';
import 'trip_plan.dart';

class MemoriesPart extends StatelessWidget {
  const MemoriesPart({
    super.key,
    required this.days,
    required this.today,
    required this.now,
    required this.onOpen,
    this.onTrips,
    this.trip,
    this.name,
  });

  /// The trip's id, and its name when they gave it one.
  final String? trip, name;

  /// In the order they are shown.
  final List<(DateTime?, List<TripItem>)> days;
  final DateTime today, now;
  final ValueChanged<TripItem> onOpen;

  /// To their other trips.
  final VoidCallback? onTrips;

  @override
  Widget build(BuildContext context) {
    // What was skipped or missed is no memory.
    bool been(TripItem i) => isOver(i, now) && i.status != 'cancelled' && (i.mark == null || i.mark == TripMark.done);
    final behind = [
      for (final (d, its) in days)
        if (its.where(been).toList() case final b when b.isNotEmpty) (d, b),
    ];
    final all = {
      for (final (_, its) in behind)
        for (final i in its) i.id: i,
    }.values;
    MakerArgs show(DateTime? day) => MakerArgs.trip(all, now: now, trip: trip, name: name, named: name != null, day: day);
    int of(ItemKind k) => all.where((i) => i.kind == k).length;
    var order = 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (behind.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.xl),
            child: Column(
              children: [
                const IconDisc(Iconsax.gallery, size: 64),
                const SizedBox(height: AppSpacing.md),
                Text(
                  'Your days gather here',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
                ),
                const SizedBox(height: 4),
                Text(
                  'Every place you have been to, day by day',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13.5, height: 1.4, color: AppColors.textSecondary),
                ),
              ],
            ),
          )
        else
          Entrance(
            child: GlanceGrid([
              Glance(Iconsax.calendar_1, 'Days', '${behind.where((d) => d.$1 != null).length}'),
              if (of(ItemKind.visit) case final n when n > 0) Glance(Iconsax.location, 'Places', '$n'),
              if (of(ItemKind.travel) case final n when n > 0) Glance(Iconsax.routing_2, 'Journeys', '$n'),
              if (of(ItemKind.stay) case final n when n > 0) Glance(Icons.hotel_outlined, 'Stays', '$n'),
            ]),
          ),
        if (behind.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.md),
          Entrance(
            order: order++,
            child: FlexDoor(args: show(null)),
          ),
          Entrance(
            order: order++,
            child: BookDoor(args: show(null)),
          ),
        ],
        for (final (d, its) in behind) ...[
          PartTitle(
            d == null
                ? 'Any day'
                : [
                    switch (daysBetween(today, d)) {
                      0 => 'Today',
                      -1 => 'Yesterday',
                      _ => dayText(d),
                    },
                    ?dayCities(its),
                  ].join('  ·  '),
            end: d == null || behind.length < 2 || !its.any((i) => i.isSight)
                ? null
                : FlexSign(args: () => show(d), label: 'Show this day'),
          ),
          Entrance(
            order: order++,
            child: _Day(items: its, onOpen: onOpen),
          ),
        ],
        if (onTrips != null) ...[
          const SizedBox(height: AppSpacing.lg),
          TextButton.icon(onPressed: onTrips, icon: const Icon(Iconsax.flag, size: 18), label: const Text('Earlier trips')),
        ],
      ],
    );
  }
}

class _Day extends StatelessWidget {
  const _Day({required this.items, required this.onOpen});

  final List<TripItem> items;
  final ValueChanged<TripItem> onOpen;

  @override
  Widget build(BuildContext context) {
    final places = [
          for (final i in items)
            if (i.isSight) i,
        ],
        rest = [
          for (final i in items)
            if (!i.isSight) i,
        ];
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (places.length == 1)
          SizedBox(
            height: 150 + 54 * scale,
            child: _Memory(item: places.single, onTap: () => onOpen(places.single)),
          )
        else if (places.isNotEmpty)
          SizedBox(
            height: 128 + 54 * scale,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              itemCount: places.length,
              separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.sm),
              itemBuilder: (_, i) => SizedBox(
                width: 200,
                child: _Memory(item: places[i], onTap: () => onOpen(places[i])),
              ),
            ),
          ),
        if (rest.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(top: places.isEmpty ? 0 : AppSpacing.sm),
            child: TripCard(
              child: Column(
                children: [
                  for (final i in rest)
                    InkWell(
                      onTap: () => onOpen(i),
                      child: Padding(
                        // The line brings the same space below itself.
                        padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm + 2, AppSpacing.md, 0),
                        child: PointLine(icon: i.icon, text: [i.label, _when(i)].where((x) => x.isNotEmpty).join(', '), maxLines: 2),
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// When it was: as it really was, else as it was planned.
String _when(TripItem i) {
  if (i.kind == ItemKind.stay) return '';
  final a = clockText(i.actualStart ?? i.start), b = clockText(i.actualEnd ?? i.end);
  return [a, b].where((x) => x.isNotEmpty).join(' to ');
}

/// A place they were at.
class _Memory extends StatefulWidget {
  const _Memory({required this.item, required this.onTap});

  final TripItem item;
  final VoidCallback onTap;

  @override
  State<_Memory> createState() => _MemoryState();
}

class _MemoryState extends State<_Memory> {
  FreePicture? _picture;

  PhotoPlace get _place {
    final s = widget.item.place;
    return (googleId: s?.gplace, name: s?.name ?? widget.item.label, lat: s?.lat, lng: s?.lng);
  }

  @override
  void initState() {
    super.initState();
    unawaited(_find());
  }

  Future<void> _find() async {
    final p = await SightPictures.instance.of(_place, placeId: widget.item.place?.placeId);
    if (mounted && p != null) setState(() => _picture = p);
  }

  @override
  Widget build(BuildContext context) {
    final i = widget.item, when = _when(i);
    return PressScale(
      child: TripCard(
        child: InkWell(
          onTap: widget.onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Only the free one: a page of many places would soon use up what Google gives for nothing.
              Expanded(
                child: PlacePicture(
                  _place,
                  free: _picture,
                  google: false,
                  meanwhile: CategoryBand(i.place?.category ?? 'sight', icon: i.icon),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.md, AppSpacing.sm),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      i.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13.5, height: 1.3, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                    ),
                    Text(
                      when.isEmpty ? 'Been there' : when,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, height: 1.4, color: AppColors.textSecondary),
                    ),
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
