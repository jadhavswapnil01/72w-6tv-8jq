// lib/features/trips/day_line.dart
//
// The days of a trip: as a strip to tap, and each as one line that opens in place.
import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../utils/app_colors.dart';
import 'plan_row.dart';
import 'trip_plan.dart';
import 'trip_widgets.dart';

/// A card of the page: the same surface for a day, a list, a line.
class TripCard extends StatelessWidget {
  const TripCard({super.key, required this.child, this.padding = EdgeInsets.zero});

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.lgAll,
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.6)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: padding, child: child),
    );
  }
}

/// All days of the trip side by side: behind, today, to come. A tap goes to the day.
class DayStrip extends StatefulWidget {
  const DayStrip({super.key, required this.first, required this.last, required this.today, required this.items, required this.onDay});

  final DateTime first, last, today;

  /// What is on each day.
  final Map<DateTime, List<TripItem>> items;
  final ValueChanged<DateTime> onDay;

  @override
  State<DayStrip> createState() => _DayStripState();
}

class _DayStripState extends State<DayStrip> {
  static const _least = 50.0;
  late final _scroll = ScrollController(initialScrollOffset: (daysBetween(widget.first, widget.today) - 2).clamp(0, 400) * _least);

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final n = daysBetween(widget.first, widget.last) + 1;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.35,
      child: LayoutBuilder(
        builder: (context, box) {
          final wide = (box.maxWidth / n).clamp(_least, 84.0);
          return SizedBox(
            height: 40 + 26 * MediaQuery.textScalerOf(context).scale(1),
            child: ListView.builder(
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              itemExtent: wide,
              itemCount: n,
              itemBuilder: (context, i) => _day(DateTime(widget.first.year, widget.first.month, widget.first.day + i)),
            ),
          );
        },
      ),
    );
  }

  Widget _day(DateTime d) {
    final its = widget.items[d] ?? const <TripItem>[], today = d == widget.today, behind = d.isBefore(widget.today);
    final ink = today
        ? AppColors.onPrimary
        : behind || its.isEmpty
        ? AppColors.textSecondary
        : AppColors.textPrimary;
    return Semantics(
      button: true,
      selected: today,
      label: '${DateFormat('EEEE d MMMM').format(d)}${today ? ', today' : ''}, ${its.isEmpty ? 'nothing planned' : '${its.length} planned'}',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.only(right: 6),
        child: Material(
          color: today ? AppColors.primary : (its.isEmpty ? Colors.transparent : AppColors.primary.withValues(alpha: behind ? 0.05 : 0.10)),
          borderRadius: AppRadii.mdAll,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              HapticFeedback.selectionClick();
              widget.onDay(d);
            },
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  DateFormat('EEE').format(d),
                  maxLines: 1,
                  style: TextStyle(fontSize: 11, height: 1.2, fontWeight: FontWeight.w600, color: ink.withValues(alpha: today ? 0.85 : 1)),
                ),
                Text('${d.day}', style: TextStyle(fontSize: 17, height: 1.25, fontWeight: FontWeight.w800, color: ink)),
                SizedBox(
                  height: 14,
                  child: behind
                      ? Icon(its.isEmpty ? Icons.remove_rounded : Icons.check_rounded, size: 13, color: its.isEmpty ? AppColors.textHint : AppColors.successText)
                      : Center(
                          child: Container(
                            width: 5,
                            height: 5,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: its.isEmpty ? Colors.transparent : (today ? AppColors.onPrimary : AppColors.primary),
                            ),
                          ),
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

/// "5 done, 1 skipped", or how much there was when nothing was ticked.
String doneWords(Iterable<TripItem> items) {
  int marked(TripMark m) => items.where((i) => i.mark == m).length;
  final done = marked(TripMark.done), left = marked(TripMark.skipped) + marked(TripMark.missed), n = items.length;
  return done + left == 0 ? '$n ${n == 1 ? 'thing' : 'things'}' : [if (done > 0) '$done done', if (left > 0) '$left skipped'].join(', ');
}

/// A day in one line. A tap opens it in place.
class DayTile extends StatelessWidget {
  const DayTile({
    super.key,
    required this.day,
    required this.today,
    required this.items,
    required this.open,
    required this.onTap,
    required this.child,
    this.onAdd,
    this.town,
    this.note,
    this.tools = const [],
    this.away,
    this.onAway,
  });

  /// Null: things without a day.
  final DateTime? day;
  final DateTime today;
  final List<TripItem> items;
  final bool open;
  final VoidCallback onTap;

  /// What the day holds, drawn once it is open.
  final Widget child;
  final VoidCallback? onAdd;

  /// Where they are that day.
  final String? town;

  /// A word beside the arrow, such as how far the day leads.
  final String? note;

  /// What else can be done with the day: [AddLine]s.
  final List<Widget> tools;

  /// The journey the day begins on, and until when: "Train 12345", "until 9:15 pm".
  final (TripItem, String)? away;
  final VoidCallback? onAway;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context), d = day;
    final off = d == null ? null : daysBetween(today, d);
    final near = switch (off) {
      0 => 'Today',
      1 => 'Tomorrow',
      -1 => 'Yesterday',
      _ => null,
    };
    final city = town ?? dayCities(items);
    final title = [?near, ?city].join('  ·  ');
    final first = items.where((i) => i.kind != ItemKind.stay).firstOrNull ?? items.firstOrNull;
    final line = off != null && off < 0
        ? doneWords(items)
        : away != null && first == null
        ? '${away!.$1.label} ${away!.$2}'
        : first == null
        ? 'Nothing planned'
        : [
            if (d != null && hasClock(first.start) && tripDay(first.start) == d) clockText(first.start),
            first.label,
            if (items.length > 1) '+${items.length - 1}',
          ].join('  ');
    return TripCard(
      child: Column(
        children: [
          Semantics(
            button: true,
            expanded: open,
            child: InkWell(
              onTap: () {
                HapticFeedback.selectionClick();
                onTap();
              },
              child: Padding(
                padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm + 2, AppSpacing.md, AppSpacing.sm + 2),
                child: Row(
                  children: [
                    if (d == null)
                      const IconDisc(Iconsax.calendar_1, size: 40)
                    else
                      MediaQuery.withClampedTextScaling(
                        maxScaleFactor: 1.3,
                        child: SizedBox(
                          width: 44,
                          child: Column(
                            children: [
                              Text(DateFormat('EEE').format(d), style: TextStyle(fontSize: 11, height: 1.2, fontWeight: FontWeight.w700, color: AppColors.primary)),
                              Text('${d.day}', style: TextStyle(fontSize: 18, height: 1.2, fontWeight: FontWeight.w800, color: AppColors.textPrimary)),
                            ],
                          ),
                        ),
                      ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title.isNotEmpty ? title : (d == null ? 'Any day' : dayText(d)),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 14.5, height: 1.3, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                          ),
                          Text(
                            line,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12.5, height: 1.4, color: AppColors.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    if (note case final n?)
                      Padding(
                        padding: const EdgeInsets.only(left: AppSpacing.sm),
                        child: Text(n, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textSecondary)),
                      ),
                    const SizedBox(width: AppSpacing.sm),
                    AnimatedRotation(
                      turns: open ? 0.5 : 0,
                      duration: still ? Duration.zero : AppMotion.medium,
                      child: Icon(Iconsax.arrow_down_1, size: 18, color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),
            ),
          ),
          AnimatedSize(
            duration: still ? Duration.zero : AppMotion.medium,
            curve: AppMotion.enter,
            alignment: Alignment.topCenter,
            child: !open
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.fromLTRB(AppSpacing.md, 0, AppSpacing.sm, AppSpacing.sm),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (away case (final leg, final until)) _Away(leg: leg, until: until, onTap: onAway),
                        child,
                        Wrap(children: [if (onAdd != null) AddLine(label: d == null ? 'Add something' : 'Add', onTap: onAdd!), ...tools]),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// "On the way until 9:15 pm": the day begins in a train of the night before.
class _Away extends StatelessWidget {
  const _Away({required this.leg, required this.until, this.onTap});

  final TripItem leg;
  final String until;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(12),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Row(
        children: [
          IconDisc(leg.icon, size: 34),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'On the way $until',
                  style: TextStyle(fontSize: 14, height: 1.3, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                ),
                Text(leg.label, style: TextStyle(fontSize: 12.5, height: 1.4, color: AppColors.textSecondary)),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

/// The quiet button at the end of a day.
class AddLine extends StatelessWidget {
  const AddLine({super.key, required this.label, required this.onTap, this.icon = Iconsax.add});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: onTap,
    icon: Icon(icon, size: 18),
    label: Text(label),
    style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm)),
  );
}

/// The title of a part of the page, with what there is to say about it in short.
class PartTitle extends StatelessWidget {
  const PartTitle(this.title, {super.key, this.note, this.done = false, this.end});

  final String title;
  final String? note;

  /// Everything of it is behind them.
  final bool done;

  /// Something to do with it.
  final Widget? end;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.xl, bottom: AppSpacing.sm),
    child: Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, height: 1.2, color: AppColors.textPrimary),
            ),
          ),
        ),
        if (note != null)
          TripChip(note!, icon: done ? Icons.check_rounded : null, color: done ? AppColors.successText : AppColors.primary),
        ?end,
      ],
    ),
  );
}
