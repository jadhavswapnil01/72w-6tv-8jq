// lib/features/trips/today_list.dart
import 'dart:async';

import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/net/connectivity_service.dart';
import '../../core/ui/glance.dart';
import '../../utils/app_colors.dart';
import '../guide/city_pack.dart' show distanceKm;
import '../map/trip_roads.dart';
import '../plans/day_plan.dart' show lengthOf;
import 'day_line.dart';
import 'plan_row.dart';
import 'trip_plan.dart';
import 'trip_sections.dart';

/// Today, hour by hour: what is left with the way between the stops, what is ticked, and where the night is spent.
class TodayList extends StatefulWidget {
  const TodayList({
    super.key,
    required this.s,
    required this.now,
    required this.onOpen,
    required this.onMark,
    required this.onAdd,
    required this.onPick,
    this.behind = 0,
    this.onNew,
    this.onArrange,
    this.onPlan,
    this.looks,
    this.onLook,
    this.roads = true,
    this.numbers = const {},
    this.spot = true,
  });

  final TripSections s;
  final DateTime now;
  final ValueChanged<TripItem> onOpen;
  final void Function(TripItem item, TripMark? mark) onMark;
  final VoidCallback onAdd;

  /// A stay for tonight is to be chosen.
  final VoidCallback onPick;

  /// By how many minutes the day runs late, and the way to new times for the rest of it.
  final int behind;
  final VoidCallback? onNew;

  /// The order of the day by hand, and a plan for a day that is still free.
  final VoidCallback? onArrange, onPlan;
  final List<TripSuggestion> Function(String item)? looks;
  final ValueChanged<TripSuggestion>? onLook;

  /// The page is in front: the way between the stops may be asked for.
  final bool roads;

  /// The number of an item's pin, by its id: only beside a map.
  final Map<String, int> numbers;

  /// The tour points at its first thing.
  final bool spot;

  @override
  State<TodayList> createState() => _TodayListState();
}

class _TodayListState extends State<TodayList> {
  Map<String, RoadLeg> _ways = const {};
  String _asked = '';

  @override
  void initState() {
    super.initState();
    unawaited(_find());
  }

  @override
  void didUpdateWidget(TodayList old) {
    super.didUpdateWidget(old);
    unawaited(_find());
  }

  /// The stops still ahead, in their order, each with the one before it.
  List<({String to, LatLng a, LatLng b})> _pairs() {
    LatLng? at(TripSpot? x) => x != null && x.placed ? LatLng(x.lat!, x.lng!) : null;
    final s = widget.s, out = <({String to, LatLng a, LatLng b})>[];
    LatLng? from;
    for (final it in [...s.today, ?s.tonight]) {
      if (it.mark == TripMark.skipped || it.status == 'cancelled') continue;
      final here = at(it.kind == ItemKind.travel ? it.from : it.place);
      if (from != null && here != null && !s.behind.contains(it.id) && it.id != s.now?.id) {
        final km = distanceKm(from.latitude, from.longitude, here.latitude, here.longitude);
        if (km > 0.15 && km < 150) out.add((to: it.id, a: from, b: here));
      }
      from = at(it.kind == ItemKind.travel ? it.to : it.place);
    }
    return out;
  }

  Future<void> _find() async {
    final pairs = _pairs(), key = pairs.join();
    if (key == _asked || !widget.roads) return;
    _asked = key;
    final legs = [for (final p in pairs) (a: p.a, b: p.b)];
    void show(List<RoadLeg?> got) {
      if (mounted && key == _asked) setState(() => _ways = {for (final (i, leg) in got.indexed) pairs[i].to: ?leg});
    }

    final known = await TripRoads.instance.known(legs);
    show(known);
    if (known.contains(null) && ConnectivityService.instance.current.serverUsable) show(await TripRoads.instance.legs(legs));
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.s, left = s.left, total = s.today.length, all = left == 0 && s.done >= s.places;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PartTitle(
          'Today',
          note: total == 0 ? null : (left > 0 ? '$left left' : (all ? 'All done' : '${s.done} of ${s.places} done')),
          done: total > 0 && all,
        ),
        TripCard(
          padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.sm, AppSpacing.xs),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.onNew != null && widget.behind >= 30) _Late(widget.behind, onNew: widget.onNew!),
              if (total == 0)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                  child: Text('Nothing planned today', style: TextStyle(fontSize: 14, color: AppColors.textSecondary)),
                ),
              DayRows(
                items: s.today,
                day: s.day,
                now: widget.now,
                on: s.seen || s.now?.kind != ItemKind.stay || widget.now.hour >= 20 || widget.now.hour < 4 ? s.now : null,
                behind: s.behind,
                tonight: s.tonight,
                ways: _ways,
                numbers: widget.numbers,
                spot: widget.spot,
                onOpen: widget.onOpen,
                onMark: widget.onMark,
                onHold: widget.onArrange,
                looks: widget.looks,
                onLook: widget.onLook,
              ),
              if (s.needsBed) _NoBed(onPick: widget.onPick),
              Wrap(
                children: [
                  AddLine(label: 'Add', onTap: widget.onAdd),
                  if (widget.onNew != null) AddLine(icon: Iconsax.clock, label: 'New times', onTap: widget.onNew!),
                  if (widget.onPlan != null) AddLine(icon: Iconsax.magic_star, label: 'Let Saarthi plan it', onTap: widget.onPlan!),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The day runs late, and what helps.
class _Late extends StatelessWidget {
  const _Late(this.minutes, {required this.onNew});

  final int minutes;
  final VoidCallback onNew;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.xs, right: AppSpacing.xs, bottom: AppSpacing.xs),
    child: Material(
      color: AppColors.warningText.withValues(alpha: 0.1),
      borderRadius: AppRadii.mdAll,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.xs, AppSpacing.xs, AppSpacing.xs),
        child: Row(
          children: [
            Icon(Iconsax.clock, size: 18, color: AppColors.warningText),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                '${lengthOf(minutes ~/ 5 * 5)} behind',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
              ),
            ),
            TextButton(onPressed: onNew, child: const Text('New times')),
          ],
        ),
      ),
    ),
  );
}

/// Nothing is booked for tonight.
class _NoBed extends StatelessWidget {
  const _NoBed({required this.onPick});

  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
    child: Row(
      children: [
        IconDisc(Iconsax.moon, size: 32, color: AppColors.warningText),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Tonight',
                style: TextStyle(fontSize: 14.5, height: 1.25, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
              ),
              Text('Not decided yet', style: TextStyle(fontSize: 12.5, height: 1.35, color: AppColors.textSecondary)),
            ],
          ),
        ),
        TextButton(onPressed: onPick, child: const Text('Pick')),
      ],
    ),
  );
}
