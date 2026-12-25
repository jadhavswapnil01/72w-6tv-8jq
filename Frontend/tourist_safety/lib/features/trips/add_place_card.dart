// lib/features/trips/add_place_card.dart
//
// "When will you go?": a place from the map, a guide or the chat joins the trip on a day of the trip, with a time if the
// traveller wants one, or as the place they stay at.
import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/presentation.dart';
import '../../utils/app_colors.dart';
import '../../widgets/app_feedback.dart';
import '../guide/city_pack.dart' show distanceKm;
import 'trip_api.dart';
import 'trip_changes.dart';
import 'trip_plan.dart';

/// The days that can be chosen with one tap: from today (or the first day of a trip still ahead) to its last day, at
/// most eight. Without a trip: today and the two days after it.
List<DateTime> daysToOffer(TripPlan plan, DateTime now) {
  final today = DateUtils.dateOnly(now);
  DateTime? first, last;
  for (final it in plan.items) {
    for (final d in [tripDay(it.start), tripDay(it.end)]) {
      if (d == null || d.isBefore(today)) continue;
      if (first == null || d.isBefore(first)) first = d;
      if (last == null || d.isAfter(last)) last = d;
    }
    final a = tripDay(it.start), b = tripDay(it.end);
    if (a != null && b != null && a.isBefore(today) && !b.isBefore(today)) first = today; // under way
  }
  // A trip that begins within three days starts the row at today all the same.
  final from = first == null || daysBetween(today, first) <= 3 ? today : first;
  final to = last == null || daysBetween(from, last) < 2 ? DateTime(from.year, from.month, from.day + 2) : last;
  return [for (var i = 0; i <= daysBetween(from, to) && i < 8; i++) DateTime(from.year, from.month, from.day + i)];
}

/// The first of [days] on which the plan has the traveller within 40 km of [spot]; today counts until 6 pm.
DateTime? dayNear(TripPlan plan, TripSpot spot, List<DateTime> days, DateTime now) {
  if (!spot.placed) return null;
  bool close(TripSpot? s) => s != null && s.placed && distanceKm(s.lat!, s.lng!, spot.lat!, spot.lng!) <= 40;
  for (final day in days) {
    if (day == DateUtils.dateOnly(now) && now.hour >= 18 && days.length > 1) continue;
    for (final it in plan.items) {
      final a = tripDay(it.start) ?? tripDay(it.end), b = tripDay(it.end) ?? a;
      if (a == null || b == null || a.isAfter(day) || b.isBefore(day)) continue;
      if (close(it.kind == ItemKind.travel ? it.to : it.place)) return day;
    }
  }
  return null;
}

/// [spot] on the trip already: the same place of the guide or of Google, or the same name within 60 m.
TripItem? onTrip(TripPlan plan, TripSpot spot) {
  for (final it in plan.items) {
    final p = it.place;
    if (p == null || it.isTown) continue;
    if (spot.placeId != null && p.placeId == spot.placeId || spot.gplace != null && p.gplace == spot.gplace) return it;
    if (p.placed && spot.placed && p.name == spot.name && distanceKm(p.lat!, p.lng!, spot.lat!, spot.lng!) < 0.06) return it;
  }
  return null;
}

/// "On your trip: Sun 27 Dec".
String onTripWords(TripItem it) => switch (tripDay(it.start)) {
  final d? => 'On your trip: ${dayText(d)}',
  _ => 'On your trip',
};

/// Asks for the day and puts [spot] on the trip, with Undo. What is on it already comes back as it is; null when it was not added.
Future<TripItem?> addPlaceToTrip(BuildContext context, TripSpot spot) async {
  final TripPlan plan;
  try {
    plan = (await TripApi.instance.kept() ?? await TripApi.instance.get()).plan;
  } catch (e) {
    debugPrint('[trip] not loaded for a new place: $e');
    if (context.mounted) AppFeedback.error(context, 'Your trip could not be loaded. Check the internet and try again.');
    return null;
  }
  if (onTrip(plan, spot) case final there?) return there;
  if (!context.mounted) return null;
  final item = await askWhen(context, spot: spot, plan: plan);
  return item == null || !context.mounted ? null : await TripChanges.instance.add(context, item);
}

/// Asks when, and gives the item to add; null when dismissed. [stay]: it is somewhere to sleep.
Future<TripItem?> askWhen(BuildContext context, {required TripSpot spot, required TripPlan plan, bool stay = false, DateTime? now}) =>
    showQuickCard<TripItem>(
      context,
      builder: (_) => _WhenCard(spot: spot, plan: plan, stay: stay, now: now ?? DateTime.now()),
    );

class _WhenCard extends StatefulWidget {
  const _WhenCard({required this.spot, required this.plan, required this.stay, required this.now});

  final TripSpot spot;
  final TripPlan plan;
  final bool stay;
  final DateTime now;

  @override
  State<_WhenCard> createState() => _WhenCardState();
}

class _WhenCardState extends State<_WhenCard> {
  late bool _stay = widget.stay;
  late final List<DateTime> _days = daysToOffer(widget.plan, widget.now);
  late DateTime? _day = dayNear(widget.plan, widget.spot, _days, widget.now) ?? _days.first;
  TimeOfDay? _time;
  int _nights = 1;

  /// A day chosen from the calendar that is not among the chips.
  DateTime? _other;

  Future<void> _pickDay() async {
    final today = DateUtils.dateOnly(widget.now);
    final d = await showDatePicker(
      context: context,
      initialDate: _day ?? today,
      firstDate: today,
      lastDate: DateTime(today.year + 3, 12, 31),
    );
    if (d == null || !mounted) return;
    setState(() {
      _day = d;
      _other = _days.contains(d) ? null : d;
    });
  }

  Future<void> _pickTime() async {
    final t = await showTimePicker(context: context, initialTime: _time ?? const TimeOfDay(hour: 10, minute: 0));
    if (t != null && mounted) setState(() => _time = t);
  }

  void _add() {
    final d = _day, t = _time;
    final String? start, end;
    if (d == null) {
      start = end = null;
    } else if (_stay) {
      start = wireDay(d);
      end = wireDay(DateTime(d.year, d.month, d.day + _nights));
    } else {
      start = t == null ? wireDay(d) : wireTime(DateTime(d.year, d.month, d.day, t.hour, t.minute));
      end = null;
    }
    HapticFeedback.lightImpact();
    Navigator.pop(
      context,
      TripItem(
        id: '',
        kind: _stay ? ItemKind.stay : ItemKind.visit,
        place: widget.spot,
        start: start,
        end: end,
        source: 'map',
      ),
    );
  }

  String _dayLabel(DateTime d) => switch (daysBetween(widget.now, d)) {
    0 => 'Today',
    1 => 'Tomorrow',
    _ => dayText(d),
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final out = _day == null ? null : DateTime(_day!.year, _day!.month, _day!.day + _nights);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          widget.spot.name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, height: 1.25),
        ),
        const SizedBox(height: AppSpacing.md),
        SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: false, icon: Icon(Iconsax.location, size: 17), label: Text('Visit')),
            ButtonSegment(value: true, icon: Icon(Icons.hotel_outlined, size: 17), label: Text('Stay here')),
          ],
          selected: {_stay},
          onSelectionChanged: (s) => setState(() => _stay = s.first),
        ),
        const SizedBox(height: AppSpacing.lg),
        _Label(_stay ? 'First night' : 'Which day?'),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: 0,
          children: [
            for (final d in [..._days, ?_other])
              ChoiceChip(
                label: Text(_dayLabel(d)),
                selected: _day == d,
                showCheckmark: false,
                onSelected: (_) => setState(() => _day = d),
              ),
            ActionChip(avatar: const Icon(Iconsax.calendar_1, size: 16), label: const Text('Another day'), onPressed: _pickDay),
          ],
        ),
        const SizedBox(height: AppSpacing.lg),
        if (_stay)
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('$_nights ${_nights == 1 ? 'night' : 'nights'}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                    if (out != null) Text('Out ${dayText(out)}', style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
                  ],
                ),
              ),
              IconButton.filledTonal(
                tooltip: 'One night less',
                onPressed: _nights > 1 ? () => setState(() => _nights--) : null,
                icon: const Icon(Iconsax.minus, size: 18),
              ),
              const SizedBox(width: AppSpacing.sm),
              IconButton.filledTonal(
                tooltip: 'One night more',
                onPressed: _nights < 60 ? () => setState(() => _nights++) : null,
                icon: const Icon(Iconsax.add, size: 18),
              ),
            ],
          )
        else
          Row(
            children: [
              Icon(Iconsax.clock, size: 18, color: scheme.onSurfaceVariant),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  _time?.format(context) ?? 'Any time',
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
              if (_time != null) TextButton(onPressed: () => setState(() => _time = null), child: const Text('Any time')),
              TextButton(onPressed: _day == null ? null : _pickTime, child: Text(_time == null ? 'Set a time' : 'Change')),
            ],
          ),
        const SizedBox(height: AppSpacing.lg),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          onPressed: _add,
          child: const Text('Add to trip'),
        ),
        if (!_stay)
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size.fromHeight(44)),
            onPressed: () {
              _day = null;
              _add();
            },
            child: const Text('Decide the day later'),
          ),
      ],
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.sm),
    child: Text(text, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textSecondary)),
  );
}
