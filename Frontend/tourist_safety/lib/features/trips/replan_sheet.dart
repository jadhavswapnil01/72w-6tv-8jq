// lib/features/trips/replan_sheet.dart
//
// The rest of today with new times, for when it runs late or early: what fits stays in its order, what no longer does is named with a place
// to put it. Nothing changes before they say so. The times stand at once, worked out on the phone; the server then looks at opening hours,
// roads and what matters most.
import 'dart:async';

import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/net/connectivity_service.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/motion.dart';
import '../../core/ui/presentation.dart';
import '../../utils/app_colors.dart';
import '../feedback/helpful_bar.dart';
import '../feedback/thumbs.dart';
import '../plans/day_plan.dart';
import '../plans/day_plan_editor.dart' show DayCheck, DayStatus;
import 'trip_day.dart';
import 'trip_plan.dart';
import 'trip_sections.dart';
import 'trip_widgets.dart';

/// What came of it: a change for the trip and how it is told, or the wish to arrange the day by hand ([change] is null then).
/// [without]: what they have seen already.
typedef Replanned = ({TripPlan Function(TripPlan now)? change, String said, Set<String> without});

Future<Replanned?> showReplan(BuildContext context, {required TripPlan plan, required TripSections s, required DateTime now, LatLng? here}) =>
    showQuickCard<Replanned>(
      context,
      builder: (_) => ReplanSheet(plan: plan, s: s, now: now, here: here),
    );

/// Where something goes that no longer fits.
enum _Put { tomorrow, anyDay, gone }

class ReplanSheet extends StatefulWidget {
  const ReplanSheet({super.key, required this.plan, required this.s, required this.now, this.here});

  final TripPlan plan;
  final TripSections s;
  final DateTime now;
  final LatLng? here;

  @override
  State<ReplanSheet> createState() => _ReplanSheetState();
}

class _ReplanSheetState extends State<ReplanSheet> {
  late final _passed = unticked(widget.s, widget.now);

  /// What is not to be planned any more: seen, or given up.
  late final _seen = {
    if (!_passed.ahead)
      for (final i in _passed.passed) i.id,
  };
  TripDay? _trip;
  PlannedDay? _day;
  List<({TripItem item, String why})> _left = const [];
  final _put = <String, _Put>{};
  DayCheck _check = DayCheck.none;
  int _turn = 0;
  bool _saving = false;
  Future<void>? _asking;

  DateTime get _tomorrow => DateTime(widget.s.day.year, widget.s.day.month, widget.s.day.day + 1);
  bool get _more => widget.s.last != null && !_tomorrow.isAfter(widget.s.last!);
  _Put _where(TripItem i) => _put[i.id] ?? (_more ? _Put.tomorrow : _Put.anyDay);

  @override
  void initState() {
    super.initState();
    _work();
  }

  void _work() {
    final on = widget.s.now, turn = ++_turn;
    final trip = TripDay.of(
      widget.plan,
      widget.s.day,
      widget.now,
      on: on?.kind == ItemKind.visit ? on : null,
      without: _seen,
      here: widget.here,
      anew: true,
    );
    _trip = trip;
    if (trip == null) {
      setState(() {
        _day = null;
        _left = const [];
        _check = DayCheck.none;
      });
      return;
    }
    final quick = fitHere(trip.day, minutesOf(trip.card['until'])!, widget.now);
    setState(() {
      _day = quick.day;
      _left = [
        for (final s in quick.left)
          if (trip.itemOf(s) case final it?) (item: it, why: 'No time left'),
      ];
      _check = DayCheck.asking;
    });
    _asking = _ask(trip, turn);
  }

  Future<void> _ask(TripDay trip, int turn) async {
    PlannedDay? made;
    var check = DayCheck.failed;
    try {
      made = await arrangeDay(trip.card, trip.day, begins: trip.day.begins, inOrder: true, fit: true, now: widget.now);
      if (made != null) check = DayCheck.done;
    } catch (e) {
      debugPrint('[trip] new times not checked: $e');
      if (ConnectivityService.instance.current.offline) check = DayCheck.offline;
    }
    if (!mounted || turn != _turn) return;
    final day = made;
    setState(() {
      _check = check;
      if (day == null) return;
      final there = {for (final s in day.steps) s.key};
      final why = {for (final x in (day.raw['left'] as List? ?? const []).whereType<Map>()) x['key']: x['text']};
      _day = day;
      _left = [
        for (final s in trip.day.steps)
          if (!there.contains(s.key) && !s.fixed)
            if (trip.itemOf(s) case final it?) (item: it, why: '${why[s.key] ?? 'No time left'}'),
      ];
    });
  }

  Future<void> _use() async {
    if (_check == DayCheck.asking) {
      setState(() => _saving = true);
      await _asking?.timeout(const Duration(seconds: 2), onTimeout: () {}); // hours that are being looked at are waited for, but not for long
      if (!mounted) return;
    }
    final trip = _trip, day = _day;
    if (trip == null || day == null) return;
    final put = {
      for (final l in _left)
        if (_where(l.item) == _Put.tomorrow) l.item.id: _tomorrow,
    };
    final gone = {
      for (final l in _left)
        if (_where(l.item) == _Put.gone) l.item.id,
    };
    final first = _left.firstOrNull?.item;
    final said = [
      if (day.steps.isNotEmpty) 'New times until ${clockOf(day.steps.last.end)}',
      if (first != null)
        _left.length == 1
            ? switch (_where(first)) {
                _Put.tomorrow => '${first.label} is tomorrow',
                _Put.anyDay => '${first.label} is under Any day',
                _Put.gone => '${first.label} is off the trip',
              }
            : '${_left.length} places moved',
    ].join('. ');
    Navigator.pop<Replanned>(context, (change: (now) => trip.into(now, day, put: put, gone: gone), said: said, without: _seen));
  }

  @override
  Widget build(BuildContext context) {
    final day = _day, steps = day?.steps ?? const <DayStep>[];
    final open = steps.where((s) => !s.fixed).isNotEmpty || _left.isNotEmpty;
    // Each finds its time tomorrow beside those that go there before it.
    var then = widget.plan;
    final times = <String, int?>{};
    for (final (:item, why: _) in _more ? _left : const <({TripItem item, String why})>[]) {
      times[item.id] = timeOn(then, item, _tomorrow, widget.now);
      if (_where(item) == _Put.tomorrow) then = movedTo(then, item, _tomorrow, widget.now);
    }
    final still = MediaQuery.disableAnimationsOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const IconDisc(Iconsax.clock, size: 44),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'The rest of today',
                    style: TextStyle(fontSize: 18, height: 1.25, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
                  ),
                  Text(
                    'From now, ${clockOf(widget.now.hour * 60 + widget.now.minute)}',
                    style: TextStyle(fontSize: 13, height: 1.4, color: AppColors.textSecondary),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (_passed.passed.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.md),
          Text(
            'Still to see?',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.textSecondary),
          ),
          const SizedBox(height: AppSpacing.xs),
          Wrap(
            spacing: AppSpacing.sm,
            children: [
              for (final i in _passed.passed)
                FilterChip(
                  label: Text(i.label),
                  selected: !_seen.contains(i.id),
                  onSelected: (yes) {
                    yes ? _seen.remove(i.id) : _seen.add(i.id);
                    _work();
                  },
                ),
            ],
          ),
        ],
        if (!open)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
            child: Text('Nothing is left to plan today.', style: TextStyle(fontSize: 14, color: AppColors.textSecondary)),
          )
        else ...[
          DayStatus(_check),
          AnimatedSize(
            duration: still ? Duration.zero : AppMotion.medium,
            curve: AppMotion.enter,
            alignment: Alignment.topCenter,
            child: Column(
              children: [
                for (final (i, s) in steps.indexed)
                  _TimeRow(key: ValueKey(s.key), step: s, item: _trip!.itemOf(s), first: i == 0, last: i == steps.length - 1),
              ],
            ),
          ),
          if (_left.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            Text(
              'Does not fit any more',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
            ),
            for (final l in _left)
              _LeftOut(
                key: ValueKey(l.item.id),
                item: l.item,
                why: l.why,
                tomorrow: times[l.item.id],
                more: _more,
                where: _where(l.item),
                onPut: (p) => setState(() => _put[l.item.id] = p),
              ),
          ],
          const SizedBox(height: AppSpacing.lg),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _saving ? () {} : _use,
              child: _saving
                  ? SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.onPrimary))
                  : const Text('Use these times'),
            ),
          ),
          SizedBox(
            width: double.infinity,
            child: TextButton(
              onPressed: () => Navigator.pop<Replanned>(context, (change: null, said: '', without: _seen)),
              child: const Text('Arrange it by hand'),
            ),
          ),
          HelpfulBar(
            place: SmartPlace.replan,
            subject: [for (final s in steps) '${s.key}@${s.start}', for (final l in _left) l.item.id].join('.'),
            label: 'Do these times work for you?',
            shown: () => {
              'now': '${widget.now}',
              'times': [for (final s in steps) '${clockOf(s.start)} to ${clockOf(s.end)} ${s.name}'],
              'left': [for (final l in _left) '${l.item.label}: ${l.why}'],
              'checked': _check.name,
            },
          ),
        ],
      ],
    );
  }
}

/// A stop with its new time, and the one it had.
class _TimeRow extends StatelessWidget {
  const _TimeRow({super.key, required this.step, required this.item, required this.first, required this.last});

  final DayStep step;
  final TripItem? item;
  final bool first, last;

  @override
  Widget build(BuildContext context) {
    final s = step, was = minutesOf(item == null || !hasClock(item!.start) ? null : wireTime(tripTime(item!.start)!).substring(11));
    final moved = was != null && !s.leaves && was != s.start, line = AppColors.textHint.withValues(alpha: 0.35);
    final way = s.travel >= 3 ? '${s.travel} min ${s.onFoot ? 'on foot' : 'on the way'}' : null;
    final facts = [?way, if (s.leaves) s.note ?? '' else '${lengthOf(s.stay)} there'].join('  ·  ');
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 70 * MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.5),
            child: Padding(
              padding: const EdgeInsets.only(top: 9),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SwapFade(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      clockOf(s.start),
                      key: ValueKey(s.start),
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.3,
                        fontWeight: FontWeight.w800,
                        color: moved ? AppColors.primary : AppColors.textPrimary,
                      ),
                    ),
                  ),
                  if (moved)
                    Semantics(
                      label: 'was ${clockOf(was)}',
                      excludeSemantics: true,
                      child: Text(
                        clockOf(was),
                        maxLines: 1,
                        style: TextStyle(fontSize: 11.5, height: 1.3, color: AppColors.textSecondary, decoration: TextDecoration.lineThrough),
                      ),
                    ),
                ],
              ),
            ),
          ),
          SizedBox(
            width: 30,
            child: Column(
              children: [
                Container(width: 2, height: 6, color: first ? Colors.transparent : line),
                IconDisc(item?.icon ?? Iconsax.location, size: 30, color: item == null ? null : kindColor(item!.kind)),
                Expanded(child: Container(width: 2, color: last ? Colors.transparent : line)),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 8, bottom: AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    s.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14.5, height: 1.25, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                  ),
                  if (facts.isNotEmpty)
                    Text(
                      facts,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, height: 1.4, color: AppColors.textSecondary),
                    ),
                  if (s.warn case final w?)
                    Text(
                      w,
                      style: TextStyle(fontSize: 12.5, height: 1.4, fontWeight: FontWeight.w600, color: AppColors.warningText),
                    ),
                ],
              ),
            ),
          ),
          if (s.fixed)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Align(
                alignment: Alignment.topCenter,
                child: Icon(Iconsax.lock, size: 16, color: AppColors.textHint, semanticLabel: 'Booked: it keeps its time'),
              ),
            ),
        ],
      ),
    );
  }
}

/// Something that no longer fits, why, and where it goes instead.
class _LeftOut extends StatelessWidget {
  const _LeftOut({
    super.key,
    required this.item,
    required this.why,
    required this.tomorrow,
    required this.more,
    required this.where,
    required this.onPut,
  });

  final TripItem item;
  final String why;

  /// When it would be tomorrow. [more]: the trip has a tomorrow.
  final int? tomorrow;
  final bool more;
  final _Put where;
  final ValueChanged<_Put> onPut;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.sm),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            IconDisc(item.icon, size: 30, color: AppColors.textSecondary),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14.5, height: 1.25, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                  ),
                  Text(why, style: TextStyle(fontSize: 12.5, height: 1.4, color: AppColors.textSecondary)),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xs),
        Wrap(
          spacing: AppSpacing.sm,
          children: [
            for (final (p, label) in [
              if (more) (_Put.tomorrow, tomorrow == null ? 'Tomorrow' : 'Tomorrow, ${clockOf(tomorrow!)}'),
              (_Put.anyDay, 'Any day'),
              (_Put.gone, 'Leave out'),
            ])
              ChoiceChip(
                showCheckmark: false,
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs, vertical: AppSpacing.sm),
                label: Text(label),
                selected: where == p,
                onSelected: (_) => onPut(p),
              ),
          ],
        ),
      ],
    ),
  );
}
