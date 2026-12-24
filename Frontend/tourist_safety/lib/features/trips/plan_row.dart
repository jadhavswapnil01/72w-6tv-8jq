// lib/features/trips/plan_row.dart
//
// One line of a day, the same on the Trip page and in the map's list: the time, a sign on the day's line, the name, what matters about it.
import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../utils/app_colors.dart';
import '../ai/assistant/chat_cards.dart' show cardIcon;
import '../map/stop_pins.dart' show StopPinIcon;
import '../map/trip_roads.dart';
import '../../app/tour/spots.dart';
import '../../app/tour/tour.dart';
import 'trip_next_up.dart';
import 'trip_plan.dart';
import 'trip_widgets.dart';

/// How [it] reads on [day] (null: it has no date): what stands in the time column, and the facts under its name.
/// [city] is the day's own city, which its rows do not repeat.
({String time, String facts}) journeyLine(TripItem it, DateTime? day, {String? city}) {
  final starts = tripDay(it.start), ends = tripDay(it.end);
  final before = day != null && starts != null && starts.isBefore(day);
  String at(String? v, String otherwise) => clockText(v).isEmpty ? otherwise : clockText(v);
  String? until() => ends == null || starts == null || ends == starts ? null : 'until ${dayText(ends)}';

  final String time;
  final List<String?> facts;
  switch (it.kind) {
    case ItemKind.travel when before:
      final from = it.from?.name ?? it.from?.city;
      time = at(it.end, 'Arrives');
      facts = [from == null ? 'Arrives' : 'Arrives from $from'];
    case ItemKind.travel:
      final from = it.from?.name ?? it.from?.city;
      final arrives = clockText(it.end);
      time = at(it.start, 'Any time');
      facts = [
        if (from != null) 'From $from',
        if (arrives.isNotEmpty)
          'arrives $arrives${ends != null && starts != null && ends.isAfter(starts) ? ' ${dayText(ends).split(' ').first}' : ''}',
        it.seat,
      ];
    case ItemKind.stay when before && ends != null && ends.isAfter(day):
      time = 'Tonight';
      facts = ['Out ${whenText(it.end)}'];
    case ItemKind.stay when before:
      time = at(it.end, 'Check out');
      facts = [if (hasClock(it.end)) 'Check out'];
    case ItemKind.stay:
      final nights = starts == null || ends == null ? 0 : daysBetween(starts, ends);
      time = at(it.start, day == null ? 'Any day' : 'Check in');
      facts = [if (hasClock(it.start)) 'Check in', if (nights > 0) '$nights night${nights == 1 ? '' : 's'}, out ${dayText(ends!)}'];
    case ItemKind.visit:
      final c = it.place?.city;
      time = before ? 'All day' : at(it.start, day == null ? 'Any day' : 'Any time');
      facts = [
        until() ?? (hasClock(it.end) && hasClock(it.start) ? 'until ${clockText(it.end)}' : null),
        if (c != null && c != city && c != it.label) c,
      ];
  }
  final line = facts.whereType<String>().where((f) => f.isNotEmpty).join(' · ');
  return (time: time, facts: line.isEmpty ? line : line[0].toUpperCase() + line.substring(1));
}

/// Where a day is spent: "Kochi", "Kochi to Munnar" on a day of travel, "Ooty, Coonoor".
String? dayCities(List<TripItem> items) {
  final cities = <String>{
    for (final it in items) ...[if (it.kind == ItemKind.travel) ?it.from?.city, ?it.spot?.city],
  }.toList();
  if (cities.isEmpty) return null;
  if (cities.length == 2 && items.any((i) => i.kind == ItemKind.travel)) return cities.join(' to ');
  return cities.length > 2 ? '${cities.take(2).join(', ')} +${cities.length - 2}' : cities.join(', ');
}

/// One thing of a day: its time, its sign on the day's line, its name and what matters about it.
class PlanRow extends StatelessWidget {
  const PlanRow({
    super.key,
    required this.item,
    required this.line,
    required this.onTap,
    this.onHold,
    this.trailing,
    this.number,
    this.first = false,
    this.last = false,
    this.on = false,
    this.over = false,
    this.look,
    this.onLook,
  });

  final TripItem item;
  final ({String time, String facts}) line;
  final VoidCallback onTap;

  /// Held: the day can be put into another order.
  final VoidCallback? onHold;

  /// At the end of the line: the circle to tick.
  final Widget? trailing;

  /// Its number on the map: the pin's head stands on the day's line instead of the sign.
  final int? number;
  final bool first;
  final bool last;

  /// It is going on now.
  final bool on;

  /// It is over already today.
  final bool over;

  /// Something about it needs a look.
  final TripSuggestion? look;
  final VoidCallback? onLook;

  static const _disc = 32.0;

  /// The room for the time. With very large text there is none beside the name: the time stands above it.
  static double _timeWidth(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return scale > 1.35 ? 0 : 68.0 * scale.clamp(1.0, 1.35);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // What is behind steps back in its colours, not in transparency: it stays readable.
    final c = over ? AppColors.textSecondary : kindColor(item.kind);
    final wide = _timeWidth(context);
    final (String, Color)? state = switch (item.status) {
      'waitlist' => ('Waitlisted', AppColors.warningText),
      'rac' => ('RAC', AppColors.warningText),
      'cancelled' => ('Cancelled', AppColors.errorText),
      _ => null,
    };
    final timed = line.time.startsWith(RegExp(r'\d'));
    final time = Text(
      line.time,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w700,
        color: on
            ? AppColors.primary
            : timed && !over
            ? AppColors.textPrimary
            : AppColors.textSecondary,
      ),
    );
    final content = Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (wide > 0)
            SizedBox(
              width: wide,
              child: Padding(padding: const EdgeInsets.only(top: 7), child: time),
            ),
          if (number case final n?)
            Semantics(
              label: 'Number $n on the map',
              child: Container(
                width: _disc,
                height: _disc,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: on ? AppColors.primary : scheme.surface, shape: BoxShape.circle),
                child: Opacity(
                  opacity: over ? 0.5 : 1,
                  child: StopPinIcon.head(n, size: on ? 26 : 30),
                ),
              ),
            )
          else
            Container(
              width: _disc,
              height: _disc,
              decoration: BoxDecoration(
                // Solid, so the day's line does not show through.
                color: on ? c : Color.alphaBlend(c.withValues(alpha: 0.14), scheme.surface),
                shape: BoxShape.circle,
              ),
              child: Icon(item.icon, size: 17, color: on ? Colors.white : c),
            ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (wide == 0) time,
                  Text(
                    item.label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14.5,
                      height: 1.25,
                      fontWeight: over ? FontWeight.w600 : FontWeight.w700,
                      color: over ? AppColors.textSecondary : AppColors.textPrimary,
                      decoration: item.mark == TripMark.skipped ? TextDecoration.lineThrough : null,
                    ),
                  ),
                  if (line.facts.isNotEmpty)
                    Text(
                      line.facts,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, height: 1.35, color: AppColors.textSecondary),
                    ),
                  if (state != null || look != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 5),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          if (state != null) TripChip(state.$1, icon: Icons.hourglass_bottom_rounded, color: state.$2),
                          if (look case final s? when s.title.isNotEmpty)
                            TripChip(
                              s.title,
                              icon: s.warn ? Iconsax.flag : cardIcon(s.icon),
                              color: s.warn ? AppColors.warningText : AppColors.primary,
                              onTap: onLook,
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
    return InkWell(
      borderRadius: AppRadii.mdAll,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      onLongPress: onHold == null
          ? null
          : () {
              HapticFeedback.mediumImpact();
              onHold!();
            },
      child: Stack(
        children: [
          if (!(first && last))
            Positioned(
              left: wide + _disc / 2 - 1,
              top: first ? 23 : 0,
              bottom: last ? null : 0,
              height: last ? 23 : null,
              width: 2,
              child: ColoredBox(color: AppColors.textHint.withValues(alpha: 0.35)),
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: content),
              if (trailing != null)
                Padding(
                  padding: const EdgeInsets.only(left: AppSpacing.xs, top: 7),
                  child: trailing,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The way from the thing above to the one below, on the day's line: "18 min  ·  7.4 km".
class WayRow extends StatelessWidget {
  const WayRow(this.leg, {super.key});

  final RoadLeg leg;

  @override
  Widget build(BuildContext context) {
    final wide = PlanRow._timeWidth(context), words = [?leg.timeText, leg.distanceText].join('  ·  ');
    return Semantics(
      label: '$words to the next',
      excludeSemantics: true,
      child: Row(
        children: [
          SizedBox(width: wide + PlanRow._disc / 2 - 1),
          Container(width: 2, height: 24, color: AppColors.textHint.withValues(alpha: 0.35)),
          const SizedBox(width: PlanRow._disc / 2 - 1 + AppSpacing.md),
          Icon(leg.mode == 'WALK' ? Icons.directions_walk : Icons.directions_car_outlined, size: 13, color: AppColors.textHint),
          const SizedBox(width: 5),
          Expanded(
            child: Text(
              words,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

/// The things of one day under each other on their line.
class DayRows extends StatelessWidget {
  const DayRows({
    super.key,
    required this.items,
    required this.day,
    required this.now,
    required this.onOpen,
    this.onMark,
    this.onHold,
    this.looks,
    this.onLook,
    this.on,
    this.tonight,
    this.behind,
    this.ways = const {},
    this.numbers = const {},
    this.spot = false,
  });

  final List<TripItem> items;

  /// Null: things without a day.
  final DateTime? day;
  final DateTime now;
  final ValueChanged<TripItem> onOpen;

  /// A place was ticked, or opened again.
  final void Function(TripItem item, TripMark? mark)? onMark;

  /// A place was held: the order of the day is to be changed.
  final VoidCallback? onHold;

  /// What there is to say about an item, the most important first.
  final List<TripSuggestion> Function(String item)? looks;
  final ValueChanged<TripSuggestion>? onLook;

  /// What is going on, and the bed at the end of the day.
  final TripItem? on, tonight;

  /// What is behind them; by the clock when nobody says.
  final Set<String>? behind;

  /// The way to an item from the one before it, by its id.
  final Map<String, RoadLeg> ways;

  /// The number of an item's pin, by its id: only beside a map.
  final Map<String, int> numbers;

  /// The tour points at the first of them.
  final bool spot;

  @override
  Widget build(BuildContext context) {
    final all = [...items, ?tonight], city = dayCities(items);
    return Column(
      children: [
        for (final (i, it) in all.indexed) ...[
          if (ways[it.id] case final leg?) WayRow(leg),
          TourSpot(
            Spots.tripItem,
            ready: spot && i == 0,
            child: _row(it, city, first: i == 0, last: i == all.length - 1, bed: identical(it, tonight)),
          ),
        ],
      ],
    );
  }

  Widget _row(TripItem it, String? city, {required bool first, required bool last, required bool bed}) {
    final said = journeyLine(it, day, city: city), look = looks?.call(it.id).firstOrNull;
    final until = tripDay(it.end), over = day != null && !bed && (behind?.contains(it.id) ?? isOver(it, now));
    return PlanRow(
      item: it,
      number: numbers[it.id],
      line: it.mark != null
          ? (time: said.time, facts: markText(it))
          : bed
          ? (time: 'Tonight', facts: until == null ? '' : 'Until ${whenText(it.end)}')
          : said,
      first: first,
      last: last,
      on: it.id == on?.id,
      over: over,
      look: over ? null : look,
      onLook: look == null || onLook == null ? null : () => onLook!(look),
      onTap: () => onOpen(it),
      onHold: it.kind == ItemKind.visit && !over ? onHold : null,
      trailing: onMark != null && canMark(it, now) ? MarkCircle(item: it, onMark: (m) => onMark!(it, m)) : null,
    );
  }
}
