// lib/features/map/journey_sheet.dart
//
// The trip over the map, read the way somebody on the road reads it: what is on, what comes next, then day by day with
// the times. A place that stands on the map carries its pin's number.
import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../utils/app_colors.dart';
import '../../widgets/loading_skeleton.dart';
import '../trips/day_groups.dart';
import '../trips/trip_api.dart';
import '../trips/trip_changes.dart';
import '../trips/trip_next_up.dart';
import '../trips/trip_plan.dart';
import '../trips/trip_widgets.dart';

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
      facts = [
        if (hasClock(it.start)) 'Check in',
        if (nights > 0) '$nights night${nights == 1 ? '' : 's'}, out ${dayText(ends!)}',
      ];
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

class JourneySheet extends StatefulWidget {
  const JourneySheet({
    super.key,
    required this.view,
    required this.numbers,
    required this.onOpen,
    required this.onDay,
    required this.onAdd,
    required this.onImport,
    required this.onPage,
    required this.onClear,
    required this.onClose,
    this.maxSize = 0.9,
    this.controller,
    this.problem,
    this.onRetry,
    this.cleared,
    this.onBringBack,
    this.now,
  });

  /// How much of the screen it takes when it opens.
  static const opensAt = 0.54;

  /// Null while it is read for the first time.
  final TripView? view;

  /// The number on the map of an item, by its id. A place without one has no spot on the map.
  final Map<String, int> numbers;
  final ValueChanged<TripItem> onOpen;

  /// The places of one day are to be shown on the map.
  final ValueChanged<List<TripItem>> onDay;
  final VoidCallback onAdd;
  final VoidCallback onImport;

  /// The whole Trip page.
  final VoidCallback onPage;
  final Future<void> Function() onClear;
  final VoidCallback onClose;

  /// The share of the screen it can grow to: up to the bar at the top.
  final double maxSize;
  final DraggableScrollableController? controller;
  final String? problem;
  final VoidCallback? onRetry;

  /// The trip cleared today, which can still come back.
  final ClearedTrip? cleared;
  final Future<void> Function()? onBringBack;
  final DateTime? now;

  @override
  State<JourneySheet> createState() => _JourneySheetState();
}

class _JourneySheetState extends State<JourneySheet> {
  static const _min = 0.18;

  bool _earlier = false;
  bool _busy = false;
  bool _closed = false;

  Future<void> _wait(Future<void> Function() work) async {
    if (_busy) return;
    HapticFeedback.selectionClick();
    setState(() => _busy = true);
    await work();
    if (mounted) setState(() => _busy = false);
  }

  /// Pulled down all the way: closed.
  bool _onSize(DraggableScrollableNotification n) {
    if (n.extent <= _min + 0.01 && !_closed) {
      _closed = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => widget.onClose());
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final v = widget.view;
    return NotificationListener<DraggableScrollableNotification>(
      onNotification: _onSize,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: DraggableScrollableSheet(
            controller: widget.controller,
            initialChildSize: JourneySheet.opensAt,
            minChildSize: _min,
            maxChildSize: widget.maxSize.clamp(JourneySheet.opensAt + 0.05, 1.0),
            snap: true,
            snapSizes: const [JourneySheet.opensAt],
            builder: (context, scroll) => Material(
              color: scheme.surface,
              elevation: 12,
              shadowColor: Colors.black54,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(AppRadii.sheet)),
              clipBehavior: Clip.antiAlias,
              child: CustomScrollView(
                // Back from a place's card, the list is where it was.
                key: const PageStorageKey('journey'),
                controller: scroll,
                slivers: [
                  PinnedHeaderSliver(
                    child: _Header(
                      plan: v?.plan,
                      busy: _busy,
                      onAdd: v == null || v.plan.isEmpty ? null : widget.onAdd,
                      onClose: widget.onClose,
                    ),
                  ),
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      AppSpacing.lg,
                      0,
                      AppSpacing.lg,
                      MediaQuery.paddingOf(context).bottom + AppSpacing.xl,
                    ),
                    sliver: SliverList.list(
                      children: v == null
                          ? [_waiting()]
                          : v.plan.isEmpty
                          ? _empty()
                          : _days(v),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _waiting() {
    if (widget.problem case final p?) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xl),
        child: Column(
          children: [
            IconDisc(Iconsax.cloud_cross, size: 52, color: AppColors.textSecondary),
            const SizedBox(height: AppSpacing.md),
            Text(
              p,
              textAlign: TextAlign.center,
              style: TextStyle(height: 1.4, color: AppColors.textSecondary),
            ),
            const SizedBox(height: AppSpacing.md),
            FilledButton.tonal(onPressed: widget.onRetry, child: const Text('Try again')),
          ],
        ),
      );
    }
    return LoadingSkeleton(
      child: Column(
        children: [
          for (var i = 0; i < 5; i++)
            _Row(
              item: const TripItem(
                id: '',
                kind: ItemKind.visit,
                place: TripSpot(name: 'Name of the place'),
              ),
              line: (time: '9:00 am', facts: 'Until 11:00 am'),
              first: i == 0,
              last: i == 4,
              onTap: () {},
            ),
        ],
      ),
    );
  }

  List<Widget> _empty() => [
    const SizedBox(height: AppSpacing.sm),
    if (widget.cleared case final c?)
      _Offer(
        icon: Iconsax.undo,
        color: AppColors.primary,
        title: 'Bring back your trip',
        line: 'Cleared at ${clockText(wireTime(c.at))}',
        busy: _busy,
        onTap: () => _wait(() async => widget.onBringBack?.call()),
      ),
    _Offer(
      icon: Iconsax.document_upload,
      color: const Color(0xFF2F6FDE),
      title: 'Send a ticket or a plan',
      line: 'Photo, PDF or a message: Saarthi reads it',
      onTap: widget.onImport,
    ),
    _Offer(
      icon: Iconsax.search_normal_1,
      color: const Color(0xFF7C3AED),
      title: 'Search for a place',
      line: 'Then pick the day',
      onTap: widget.onAdd,
    ),
    _Offer(
      icon: Icons.touch_app_outlined,
      color: const Color(0xFF0E9F6E),
      title: 'Hold the map',
      line: 'Keep a finger on any spot to add it',
      onTap: widget.onClose,
    ),
  ];

  List<Widget> _days(TripView v) {
    final now = widget.now ?? DateTime.now();
    final today = DateUtils.dateOnly(now);
    final days = groupDays(v.plan.byDay(), now);
    final on = itemOnNow(v.plan.items, now);
    final next = nextItem(v.plan.items, now, after: on);

    List<Widget> day(DateTime? d, List<TripItem> items) {
      final city = dayCities(items);
      final isToday = d == today;
      return [
        _DayTitle(
          day: d,
          today: today,
          city: city,
          onMap: items.any((i) => widget.numbers.containsKey(i.id)) ? () => widget.onDay(items) : null,
        ),
        for (final (i, it) in items.indexed)
          _Row(
            item: it,
            line: journeyLine(it, d, city: city),
            number: widget.numbers[it.id],
            first: i == 0,
            last: i == items.length - 1,
            on: isToday && it.id == on?.id,
            over: isToday && (itemEnd(it)?.isBefore(now) ?? false),
            look: v.forItem(it.id).where((s) => s.warn).firstOrNull,
            onLook: widget.onPage,
            onTap: () => widget.onOpen(it),
          ),
      ];
    }

    return [
      if (widget.problem != null && v.keptAt != null)
        Padding(
          padding: const EdgeInsets.only(top: AppSpacing.xs),
          child: PointLine(icon: Iconsax.cloud_cross, text: 'As it was ${whenText(wireTime(v.keptAt!))}'),
        ),
      if (on != null || next != null)
        _NowNext(on: on, next: next, now: now, numbers: widget.numbers, onOpen: widget.onOpen),
      if (days.today.isNotEmpty)
        ...day(today, days.today)
      else if (days.freeDay) ...[
        _DayTitle(day: today, today: today),
        _Offer(
          icon: Iconsax.sun_1,
          color: AppColors.warning,
          title: 'A free day',
          line: 'Add something for today',
          onTap: widget.onAdd,
        ),
      ],
      for (final (d, items) in days.coming) ...day(d, items),
      if (days.anyDay.isNotEmpty) ...day(null, days.anyDay),
      if (days.over)
        for (final (d, items) in days.earlier) ...day(d, items)
      else if (days.earlier.isNotEmpty) ...[
        const SizedBox(height: AppSpacing.md),
        _Earlier(days: days.earlier.length, open: _earlier, onTap: () => setState(() => _earlier = !_earlier)),
        if (_earlier)
          for (final (d, items) in days.earlier.reversed) ...day(d, items),
      ],
      const SizedBox(height: AppSpacing.lg),
      Row(
        children: [
          Expanded(
            child: FilledButton.tonalIcon(
              onPressed: widget.onPage,
              icon: const Icon(Iconsax.routing_2, size: 17),
              label: const FittedBox(fit: BoxFit.scaleDown, child: Text('Open trip page')),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          TextButton.icon(
            onPressed: _busy ? null : () => _wait(widget.onClear),
            style: TextButton.styleFrom(foregroundColor: AppColors.errorText),
            icon: const Icon(Iconsax.trash, size: 17),
            label: const Text('Clear trip'),
          ),
        ],
      ),
    ];
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.plan, required this.onClose, this.onAdd, this.busy = false});

  final TripPlan? plan;
  final VoidCallback onClose;
  final VoidCallback? onAdd;
  final bool busy;

  /// "Mon 21 Dec to Mon 28 Dec".
  static String? _dates(TripPlan p) {
    final days = [
      for (final i in p.items) ...[?tripDay(i.start), ?tripDay(i.end)],
    ]..sort();
    if (days.isEmpty) return null;
    return days.first == days.last ? dayText(days.first) : '${dayText(days.first)} to ${dayText(days.last)}';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final p = plan;
    final sub = p == null
        ? 'Reading your trip'
        : p.isEmpty
        ? 'Nothing planned yet'
        : (_dates(p) ?? '${p.items.length} thing${p.items.length == 1 ? '' : 's'}, no dates yet');
    return ColoredBox(
      color: scheme.surface,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: AppSpacing.sm),
          Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(color: scheme.outlineVariant, borderRadius: AppRadii.pillAll),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.xs, AppSpacing.sm, AppSpacing.xs),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        p?.title ?? 'Your journey',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 19, height: 1.25, fontWeight: FontWeight.w800),
                      ),
                      Text(
                        sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                ),
                if (busy)
                  const Padding(
                    padding: EdgeInsets.all(14),
                    child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                  )
                else if (onAdd != null)
                  IconButton(
                    tooltip: 'Add a place',
                    onPressed: onAdd,
                    icon: Icon(Iconsax.add_circle, color: AppColors.primary),
                  ),
                IconButton(tooltip: 'Close', onPressed: onClose, icon: const Icon(Icons.close_rounded, size: 21)),
              ],
            ),
          ),
          Divider(height: 1, color: scheme.outlineVariant.withValues(alpha: 0.4)),
        ],
      ),
    );
  }
}

/// What is on and what comes next, each with how long: the two answers looked for first.
class _NowNext extends StatelessWidget {
  const _NowNext({
    required this.on,
    required this.next,
    required this.now,
    required this.numbers,
    required this.onOpen,
  });

  final TripItem? on;
  final TripItem? next;
  final DateTime now;
  final Map<String, int> numbers;
  final ValueChanged<TripItem> onOpen;

  @override
  Widget build(BuildContext context) {
    final on = this.on, next = this.next;
    Widget row(TripItem it, String label, String line, Color c) => InkWell(
      onTap: () => onOpen(it),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(color: c, borderRadius: AppRadii.mdAll),
              child: Icon(it.icon, size: 20, color: Colors.white),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppColors.primary),
                  ),
                  Text(
                    it.label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15.5, height: 1.25, fontWeight: FontWeight.w700),
                  ),
                  if (line.isNotEmpty)
                    Text(
                      line,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, height: 1.4, color: AppColors.textSecondary),
                    ),
                ],
              ),
            ),
            if (numbers[it.id] case final n?) ...[const SizedBox(width: AppSpacing.sm), _Number(n)],
          ],
        ),
      ),
    );

    // Today needs no date beside its time.
    String when(String? v) => tripDay(v) == DateUtils.dateOnly(now) && hasClock(v) ? clockText(v) : whenText(v);
    String ends(TripItem it) =>
        it.end == null ? it.spot?.city ?? '' : '${it.kind == ItemKind.travel ? 'Arrives' : 'Until'} ${when(it.end)}';

    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md),
      child: Material(
        color: AppColors.primary.withValues(alpha: 0.08),
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.lgAll,
          side: BorderSide(color: AppColors.primary.withValues(alpha: 0.22)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            if (on != null) row(on, 'Now', ends(on), kindColor(on.kind)),
            if (on != null && next != null)
              Divider(height: 1, indent: 64, color: AppColors.primary.withValues(alpha: 0.18)),
            if (next != null)
              row(
                next,
                'Next, ${untilText(tripTime(next.start)!, now, clock: hasClock(next.start))}',
                [
                  when(next.start),
                  if (next.kind == ItemKind.travel) ?next.from?.name else ?next.spot?.city,
                ].join(' · '),
                kindColor(next.kind),
              ),
          ],
        ),
      ),
    );
  }
}

class _DayTitle extends StatelessWidget {
  const _DayTitle({required this.day, required this.today, this.city, this.onMap});

  final DateTime? day;
  final DateTime today;
  final String? city;
  final VoidCallback? onMap;

  @override
  Widget build(BuildContext context) {
    final d = day;
    final name = d == null
        ? 'No day yet'
        : switch (daysBetween(today, d)) {
            0 => 'Today',
            1 => 'Tomorrow',
            _ => dayText(d),
          };
    final sub = [if (d != null && name != dayText(d)) dayText(d), ?city].join(' · ');
    final c = d == today ? AppColors.primary : AppColors.textPrimary;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md),
      child: InkWell(
        borderRadius: AppRadii.mdAll,
        onTap: onMap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
          child: Row(
            children: [
              Text(
                name,
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: c),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
                ),
              ),
              if (onMap != null)
                Tooltip(
                  message: 'Show this day on the map',
                  child: Icon(Iconsax.map_1, size: 18, color: AppColors.primary),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The pin's number, as it stands on the map.
class _Number extends StatelessWidget {
  const _Number(this.n);

  final int n;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Number $n on the map',
    excludeSemantics: true,
    child: Container(
      constraints: const BoxConstraints(minWidth: 24),
      height: 24,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment: Alignment.center,
      decoration: BoxDecoration(color: AppColors.primary, borderRadius: AppRadii.pillAll),
      child: Text(
        '$n',
        textScaler: TextScaler.noScaling,
        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppColors.onPrimary),
      ),
    ),
  );
}

/// One thing of a day: its time, its sign on the day's line, its name and what matters about it.
class _Row extends StatelessWidget {
  const _Row({
    required this.item,
    required this.line,
    required this.onTap,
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

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = kindColor(item.kind);
    final wide = 64.0 * MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.4);
    final (String, Color)? state = switch (item.status) {
      'waitlist' => ('Waitlisted', AppColors.warningText),
      'rac' => ('RAC', AppColors.warningText),
      'cancelled' => ('Cancelled', AppColors.errorText),
      _ => null,
    };
    final timed = line.time.startsWith(RegExp(r'\d'));
    final content = Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: wide,
            child: Padding(
              padding: const EdgeInsets.only(top: 7),
              child: Text(
                line.time,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: on
                      ? AppColors.primary
                      : timed
                      ? AppColors.textPrimary
                      : AppColors.textSecondary,
                ),
              ),
            ),
          ),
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
                  Text(
                    item.label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14.5, height: 1.25, fontWeight: FontWeight.w700),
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
                            TripChip(s.title, icon: Iconsax.flag, color: AppColors.warningText, onTap: onLook),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          if (number case final n?)
            Padding(padding: const EdgeInsets.only(top: 4), child: _Number(n))
          else if (item.kind != ItemKind.travel && !(item.spot?.placed ?? false))
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Tooltip(
                message: 'Not found on the map yet',
                child: Icon(Iconsax.location_slash, size: 18, color: AppColors.textHint),
              ),
            ),
        ],
      ),
    );
    return Opacity(
      opacity: over ? 0.5 : 1,
      child: InkWell(
        borderRadius: AppRadii.mdAll,
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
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
            content,
          ],
        ),
      ),
    );
  }
}

class _Earlier extends StatelessWidget {
  const _Earlier({required this.days, required this.open, required this.onTap});

  final int days;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainer,
      borderRadius: AppRadii.mdAll,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.md),
          child: Row(
            children: [
              Icon(Iconsax.clock, size: 18, color: AppColors.textSecondary),
              const SizedBox(width: AppSpacing.sm + 2),
              Expanded(
                child: Text(
                  'Earlier: $days day${days == 1 ? '' : 's'}',
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                ),
              ),
              AnimatedRotation(
                turns: open ? 0.5 : 0,
                duration: AppMotion.medium,
                child: Icon(Iconsax.arrow_down_1, size: 18, color: AppColors.textSecondary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One thing that can be done next, as a row.
class _Offer extends StatelessWidget {
  const _Offer({
    required this.icon,
    required this.color,
    required this.title,
    required this.line,
    required this.onTap,
    this.busy = false,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String line;
  final VoidCallback onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Material(
        color: scheme.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.lgAll,
          side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: busy
              ? null
              : () {
                  HapticFeedback.selectionClick();
                  onTap();
                },
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Row(
              children: [
                IconDisc(icon, color: color, size: 40),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
                      Text(line, style: TextStyle(fontSize: 12.5, height: 1.35, color: AppColors.textSecondary)),
                    ],
                  ),
                ),
                if (busy)
                  const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                else
                  Icon(Iconsax.arrow_right_3, size: 16, color: AppColors.textSecondary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
