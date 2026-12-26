// lib/features/trips/shift_sheet.dart
//
// The whole trip, or the rest of it, some days later or earlier. The times stay, and a ticket keeps its date until they say it was changed.
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/presentation.dart';
import '../../utils/app_colors.dart';
import 'trip_changes.dart';
import 'trip_plan.dart';

/// The plan with what begins from [first] on moved by [days]; the same rules as the server's (trips/plan.py `shift`). [only]: one trip of several.
({TripPlan plan, Set<String> moved, List<TripItem> stayed}) shifted(
  TripPlan plan,
  int days, {
  required DateTime first,
  required DateTime now,
  bool booked = false,
  Set<String>? only,
}) {
  String? on(String? v) {
    final t = tripTime(v);
    if (t == null) return v;
    final to = DateTime(t.year, t.month, t.day + days, t.hour, t.minute);
    return hasClock(v) ? wireTime(to) : wireDay(to);
  }

  final moved = <String>{}, stayed = <TripItem>[], out = <TripItem>[], around = <String>{};
  final today = DateTime(now.year, now.month, now.day), mine = [for (final i in plan.items) if (only == null || only.contains(i.id)) i];
  // On the way already, and no ride today that still takes them on: what begins today is where they are.
  final there =
      mine.any((i) => tripDay(i.start)?.isBefore(today) ?? false) &&
      !mine.any(
        (i) =>
            i.kind == ItemKind.travel && i.mark == null && i.status != 'cancelled' && i.actualStart == null && tripDay(i.start) == today &&
            (!hasClock(i.start) || tripTime(i.start)!.isAfter(now)),
      );
  for (final it in plan.items) {
    final day = tripDay(it.start), keeps = (it.locked || it.ref != null) && !booked;
    out.add(it);
    if (day == null || it.mark != null || it.status == 'cancelled' || (only != null && !only.contains(it.id))) continue;
    final place = it.kind == ItemKind.stay || it.isTown;
    if (day.isBefore(first) || (there && place && day == today)) {
      // Where they are when the rest slips: they stay as much longer.
      if (!keeps && place && !(tripDay(it.end) ?? day).isBefore(first)) around.add(it.id);
      continue;
    }
    if (it.actualStart != null || (hasClock(it.start) && tripTime(it.start)!.isBefore(now))) continue;
    if (keeps) {
      stayed.add(it);
      continue;
    }
    moved.add(it.id);
    out.last = it.copyWith(start: on(it.start), end: on(it.end));
  }
  if (moved.isNotEmpty) {
    for (final (n, it) in out.indexed) {
      if (!around.contains(it.id)) continue;
      final end = on(it.end);
      if (end == null || tripDay(end)!.isBefore(tripDay(it.start)!)) continue;
      moved.add(it.id);
      out[n] = it.copyWith(end: end);
    }
  }
  return (plan: plan.withItems(out), moved: moved, stayed: stayed);
}

String _days(int n) => '${n.abs()} ${n.abs() == 1 ? 'day' : 'days'} ${n < 0 ? 'earlier' : 'later'}';

String _things(int n) => n == 1 ? '1 thing' : '$n things';

/// Asks by how much, and moves it, with Undo. [only]: the ids of the trip that is meant.
Future<bool> shiftTrip(BuildContext context, TripPlan plan, DateTime now, {Set<String>? only}) async {
  final pick = await showQuickCard<({int days, DateTime first, bool booked})>(
    context,
    builder: (_) => ShiftSheet(plan: plan, now: now, only: only),
  );
  if (pick == null || !context.mounted) return false;
  ({TripPlan plan, Set<String> moved, List<TripItem> stayed}) go(TripPlan p) =>
      shifted(p, pick.days, first: pick.first, now: now, booked: pick.booked, only: only);
  final kept = go(plan).stayed.length;
  return TripChanges.instance.apply(
    context,
    (p) => go(p).plan,
    said: [
      'Moved: ${_days(pick.days)}',
      if (kept > 0) kept == 1 ? 'one ticket keeps its date' : '$kept tickets keep their date',
    ].join(' · '),
  );
}

class ShiftSheet extends StatefulWidget {
  const ShiftSheet({super.key, required this.plan, required this.now, this.only});

  final TripPlan plan;
  final DateTime now;
  final Set<String>? only;

  @override
  State<ShiftSheet> createState() => _ShiftSheetState();
}

class _ShiftSheetState extends State<ShiftSheet> {
  int _by = 1;
  DateTime? _from;
  bool _booked = false;

  DateTime get _today => DateTime(widget.now.year, widget.now.month, widget.now.day);

  DateTime get _first => _from ?? _today;

  /// The first day on which something can move, and the last one of the trip.
  (DateTime?, DateTime?) get _span {
    final all = shifted(widget.plan, 1, first: _first, now: widget.now, booked: true, only: widget.only);
    final days = [
      for (final (n, i) in widget.plan.items.indexed)
        if (all.plan.items[n].start != i.start) ?tripDay(i.start),
    ]..sort();
    return (days.firstOrNull, days.lastOrNull);
  }

  Future<void> _pick(DateTime? last) async {
    final day = await showDatePicker(
      context: context,
      helpText: 'Move from which day on?',
      initialDate: _first,
      firstDate: _today,
      lastDate: last == null || last.isBefore(_first) ? _first : last,
    );
    if (day != null && mounted) setState(() => _from = day);
  }

  @override
  Widget build(BuildContext context) {
    final (start, last) = _span;
    // Never into the past.
    final least = start == null ? 0 : -daysBetween(_today, start), by = _by < least ? least : _by;
    final all = shifted(widget.plan, by, first: _first, now: widget.now, booked: true, only: widget.only);
    final to = shifted(widget.plan, by, first: _first, now: widget.now, booked: _booked, only: widget.only);
    final n = to.moved.where((id) => widget.plan.items.any((i) => i.id == id && !i.isTown)).length;
    final tickets = [for (final i in widget.plan.items) if (all.moved.contains(i.id) && (i.locked || i.ref != null)) i].length;
    final grey = TextStyle(fontSize: 13, height: 1.4, color: AppColors.textSecondary);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Move the dates',
          style: TextStyle(fontSize: 18, height: 1.25, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
        ),
        Text('By whole days. The times stay as they are.', style: grey),
        const SizedBox(height: AppSpacing.md),
        Row(
          children: [
            IconButton.outlined(
              tooltip: 'A day earlier',
              onPressed: by - (by == 1 ? 2 : 1) < least ? null : () => setState(() => _by = by == 1 ? -1 : by - 1),
              icon: const Icon(Iconsax.minus),
            ),
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Column(
                  children: [
                    Text(
                      _days(by),
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 22, height: 1.25, fontWeight: FontWeight.w800, color: AppColors.primary),
                    ),
                    if (start != null)
                      Text(
                        '${dayText(start)} becomes ${dayText(DateTime(start.year, start.month, start.day + by))}',
                        textAlign: TextAlign.center,
                        style: grey,
                      ),
                  ],
                ),
              ),
            ),
            IconButton.outlined(
              tooltip: 'A day later',
              onPressed: by >= 365 ? null : () => setState(() => _by = by == -1 ? 1 : by + 1),
              icon: const Icon(Iconsax.add),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.xs,
          children: [
            ChoiceChip(
              label: const Text('Everything ahead'),
              selected: _from == null,
              showCheckmark: false,
              onSelected: (_) => setState(() => _from = null),
            ),
            ChoiceChip(
              label: Text(_from == null ? 'From a day on' : 'From ${dayText(_from!)}'),
              selected: _from != null,
              showCheckmark: false,
              onSelected: (_) => _pick(last),
            ),
          ],
        ),
        if (tickets > 0) ...[
          const SizedBox(height: AppSpacing.sm),
          MergeSemantics(
            child: InkWell(
              borderRadius: AppRadii.mdAll,
              onTap: () => setState(() => _booked = !_booked),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                child: Row(
                  children: [
                    const IconDisc(Iconsax.ticket, size: 38),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _booked
                                ? (tickets == 1 ? 'The ticket moves along' : '$tickets tickets move along')
                                : (tickets == 1 ? 'One ticket keeps its date' : '$tickets tickets keep their date'),
                            style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                          ),
                          Text(_booked ? 'You changed the booking too' : tickets == 1 ? 'Was it changed as well?' : 'Were they changed as well?', style: grey),
                        ],
                      ),
                    ),
                    Switch(value: _booked, onChanged: (v) => setState(() => _booked = v)),
                  ],
                ),
              ),
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.md),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: by == 0 || to.moved.isEmpty ? null : () => Navigator.pop(context, (days: by, first: _first, booked: _booked)),
            child: Text(to.moved.isEmpty ? 'Nothing to move' : n == 0 ? 'Move' : 'Move ${_things(n)}'),
          ),
        ),
      ],
    );
  }
}
