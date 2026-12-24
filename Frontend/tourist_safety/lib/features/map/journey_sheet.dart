// lib/features/map/journey_sheet.dart
//
// The trip over the map, at three heights: what is on now with the map behind it, today with its ticks, every day with what it costs.
// It draws the same parts as the Trip page; a place that stands on the map carries its pin.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/motion.dart';
import '../../utils/app_colors.dart';
import '../../widgets/loading_skeleton.dart';
import '../home/now_card.dart' show NowData;
import '../me/me_store.dart';
import '../trips/day_line.dart';
import '../trips/money.dart' show rupees;
import '../trips/now_faces.dart' show FaceAction, FaceDo, NowFace, faceOf;
import '../trips/plan_day_page.dart' show openPlanDay;
import '../trips/plan_row.dart';
import '../trips/today_list.dart';
import '../trips/trip_api.dart';
import '../trips/trip_changes.dart';
import '../trips/trip_day.dart' show townOn;
import '../trips/trip_money.dart';
import '../trips/trip_parts.dart';
import '../trips/trip_plan.dart';
import '../trips/trip_sections.dart';

class JourneySheet extends StatefulWidget {
  const JourneySheet({
    super.key,
    required this.view,
    required this.numbers,
    required this.onOpen,
    required this.onMark,
    required this.onFace,
    required this.onDay,
    required this.onAdd,
    required this.onImport,
    required this.onPage,
    required this.onClear,
    required this.onClose,
    this.kmOf,
    this.onHeight,
    this.maxSize = 0.9,
    this.controller,
    this.problem,
    this.onRetry,
    this.cleared,
    this.onBringBack,
    this.now,
  });

  /// How much of the screen it takes when it opens.
  static const half = 0.5;

  /// Its lowest height as a share of [height]: the handle, the title and what is on now.
  static double low(BuildContext context, double height) {
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final px = 58 + (41 * scale).clamp(48, 200) + 52 * scale + MediaQuery.paddingOf(context).bottom;
    return (px / height).clamp(0.12, 0.44);
  }

  /// Null while it is read for the first time.
  final TripView? view;

  /// The number on the map of an item, by its id. A place without one has no spot on the map.
  final Map<String, int> numbers;
  final ValueChanged<TripItem> onOpen;

  /// A place was ticked, or opened again.
  final void Function(TripItem item, TripMark? mark) onMark;

  /// A button beside what is on now.
  final void Function(FaceDo act, NowFace face) onFace;

  /// The places of one day are to stand out on the map; null: all of them again.
  final ValueChanged<DateTime?> onDay;
  final VoidCallback onAdd;
  final VoidCallback onImport;

  /// The Trip page, or one part of it.
  final ValueChanged<TripPart> onPage;
  final Future<void> Function() onClear;
  final VoidCallback onClose;

  /// How far a day leads, once every road of it is known.
  final double? Function(DateTime day)? kmOf;

  /// It came to rest at another height (a share of the screen).
  final ValueChanged<double>? onHeight;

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
  /// Pulled below its lowest height it closes.
  static const _shut = 0.04;

  /// Which days stand open; the page decides where nobody did.
  final _days = <DateTime?, bool>{};
  final _others = <String>{};
  bool _earlier = false, _busy = false, _closed = false;
  double _low = 0.2, _rest = JourneySheet.half;
  ScrollController? _scroll;
  num? _degrees;

  @override
  void initState() {
    super.initState();
    unawaited(TripMoney.instance.ready());
    unawaited(
      NowData.kept().then((d) {
        if (mounted && d?.tempC != null) setState(() => _degrees = d!.tempC);
      }),
    );
  }

  Future<void> _wait(Future<void> Function() work) async {
    if (_busy) return;
    HapticFeedback.selectionClick();
    setState(() => _busy = true);
    await work();
    if (mounted) setState(() => _busy = false);
  }

  bool _onSize(DraggableScrollableNotification n) {
    if (n.extent <= _shut + 0.01) {
      if (!_closed) {
        _closed = true;
        WidgetsBinding.instance.addPostFrameCallback((_) => widget.onClose());
      }
      return false;
    }
    for (final rest in [_low, JourneySheet.half, n.maxExtent]) {
      if ((n.extent - rest).abs() > 0.002 || (rest - _rest).abs() < 0.002) continue;
      _rest = rest;
      final top = _scroll;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        // Low, it shows what is on now, wherever the list was.
        if (rest == _low && top != null && top.hasClients && top.offset > 0) top.jumpTo(0);
        widget.onHeight?.call(rest);
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => NotificationListener<DraggableScrollableNotification>(
    onNotification: _onSize,
    child: Align(
      alignment: Alignment.bottomCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: LayoutBuilder(
          builder: (context, box) {
            _low = JourneySheet.low(context, box.maxHeight);
            return DraggableScrollableSheet(
              controller: widget.controller,
              initialChildSize: JourneySheet.half,
              minChildSize: _shut,
              maxChildSize: widget.maxSize.clamp(JourneySheet.half + 0.05, 1.0),
              snap: true,
              snapSizes: [_low, JourneySheet.half],
              builder: (context, scroll) => _sheet(context, _scroll = scroll),
            );
          },
        ),
      ),
    ),
  );

  Widget _sheet(BuildContext context, ScrollController scroll) => ValueListenableBuilder(
    valueListenable: MeStore.instance.state,
    builder: (context, me, _) {
      final v = widget.view, now = widget.now ?? DateTime.now(), trip = v?.tripOn(dayMeant(now));
      final items = v?.itemsOf(trip) ?? const <TripItem>[], s = v == null || v.plan.isEmpty ? null : sectionsOf(items, now, me: me);
      return Material(
        color: AppColors.background,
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
                title: trip?.title ?? v?.plan.title ?? 'Your journey',
                line: v == null
                    ? 'Reading your trip'
                    : s == null
                    ? 'Nothing planned yet'
                    : _about(s),
                busy: _busy,
                onAdd: s == null ? null : widget.onAdd,
                onClose: widget.onClose,
              ),
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.xs, AppSpacing.lg, MediaQuery.paddingOf(context).bottom + AppSpacing.xl),
              sliver: SliverList.list(
                children: v == null
                    ? [_waiting()]
                    : s == null
                    ? _empty()
                    : _parts(v, trip, items, s, now, faceOf(s, now, me: me)),
              ),
            ),
          ],
        ),
      );
    },
  );

  /// "Day 2 of 4  ·  31 C  ·  42 km today".
  String _about(TripSections s) {
    final n = s.dayNumber, km = s.stage == TripStage.on ? widget.kmOf?.call(s.day) : null;
    return [
      if (n != null)
        s.days > 1 ? 'Day $n of ${s.days}' : dayText(s.day)
      else if (s.first case final a?)
        s.last == null || s.last == a ? dayText(a) : '${dayText(a)} to ${dayText(s.last!)}'
      else
        'No dates yet',
      if (_degrees case final d? when s.stage == TripStage.on) '${d.round()}\u00b0 now',
      if (km != null && km >= 1) '${km.round()} km today',
    ].join('  ·  ');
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
            PlanRow(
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

  List<Widget> _parts(TripView v, TripBrief? trip, List<TripItem> items, TripSections s, DateTime now, NowFace face) {
    Widget rows(List<TripItem> its, DateTime? day) => DayRows(
      items: its,
      day: day,
      now: now,
      onOpen: widget.onOpen,
      onMark: widget.onMark,
      looks: v.forItem,
      onLook: (_) => widget.onPage(TripPart.plan),
      on: s.now,
      numbers: widget.numbers,
    );

    bool shown(List<TripItem> its) => its.any((i) => widget.numbers.containsKey(i.id));

    Widget tile(DateTime? day, List<TripItem> its) {
      final open = _days[day] ?? (day != null && day == s.openDay), km = day == null ? null : widget.kmOf?.call(day);
      final town = its.isEmpty && day != null ? townOn(v.plan.withItems(items), day) : null;
      final free = day != null && !day.isBefore(s.day) && its.where((i) => i.kind == ItemKind.visit).length < 2;
      final plan = free ? townOn(v.plan.withItems(items), day) : null;
      return Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.sm),
        child: DayTile(
          day: day,
          today: s.day,
          items: its,
          open: open,
          note: km == null || km < 1 ? null : '${km.round()} km',
          onTap: () {
            setState(() => _days[day] = !open);
            // The map behind shows the day that is read.
            if (day != null && shown(its)) widget.onDay(open ? null : day);
          },
          onAdd: day != null && day.isBefore(s.day) ? null : widget.onAdd,
          town: town?.city,
          tools: [
            if (plan != null)
              AddLine(icon: Iconsax.magic_star, label: 'Let Saarthi plan it', onTap: () => unawaited(openPlanDay(context, day!, plan))),
          ],
          child: rows(its, day),
        ),
      );
    }

    final others = [
      for (final t in v.trips)
        if (t.id != trip?.id && (t.from?.isAfter(s.day) ?? true)) t,
    ];
    return [
      _Now(face: face, onDo: (act) => widget.onFace(act, face), onOpen: face.item == null ? null : () => widget.onOpen(face.item!)),
      if (widget.problem != null && v.keptAt != null)
        Padding(
          padding: const EdgeInsets.only(top: AppSpacing.md),
          child: PointLine(icon: Iconsax.cloud_cross, text: 'As it was ${whenText(wireTime(v.keptAt!))}'),
        ),
      if (s.stage == TripStage.on)
        TodayList(
          s: s,
          now: now,
          onOpen: widget.onOpen,
          onMark: widget.onMark,
          looks: v.forItem,
          onLook: (_) => widget.onPage(TripPart.plan),
          onAdd: widget.onAdd,
          onPick: () => widget.onFace(FaceDo.bed, face),
          numbers: widget.numbers,
          spot: false,
        ),
      if (s.ahead.isNotEmpty) ...[PartTitle(s.stage == TripStage.on ? 'Coming up' : 'Day by day'), for (final (d, its) in s.ahead) tile(d, its)],
      if (s.anyDay.isNotEmpty) ...[const PartTitle('Any day'), tile(null, s.anyDay)],
      if (s.stage == TripStage.over) ...[
        const PartTitle('Day by day'),
        if (s.today.isNotEmpty) tile(s.day, s.today),
        for (final (d, its) in s.earlier) tile(d, its),
      ] else if (s.earlier.isNotEmpty) ...[
        const SizedBox(height: AppSpacing.lg),
        _Fold(
          icon: Iconsax.clock,
          title: 'Earlier',
          line: '${s.earlier.length} day${s.earlier.length == 1 ? '' : 's'}',
          open: _earlier,
          onTap: () => setState(() => _earlier = !_earlier),
        ),
        const SizedBox(height: AppSpacing.sm),
        if (_earlier)
          for (final (d, its) in s.earlier) tile(d, its),
      ],
      if (trip != null) _Money(trip: trip.id, onTap: () => widget.onPage(TripPart.money)),
      // The numbers of the trips after this one are on the map as well.
      for (final t in others) ...[
        const SizedBox(height: AppSpacing.sm),
        _Fold(
          icon: Iconsax.calendar_1,
          title: t.title,
          line: t.from == null ? 'No dates yet' : dayText(t.from!),
          open: _others.contains(t.id),
          onTap: () => setState(() => _others.contains(t.id) ? _others.remove(t.id) : _others.add(t.id)),
        ),
        if (_others.contains(t.id)) ...[
          const SizedBox(height: AppSpacing.sm),
          for (final (d, its) in TripPlan(items: v.itemsOf(t)).byDay()) tile(d, its),
        ],
      ],
      const SizedBox(height: AppSpacing.lg),
      Row(
        children: [
          Expanded(
            child: FilledButton.tonalIcon(
              onPressed: () => widget.onPage(TripPart.plan),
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
  const _Header({required this.title, required this.line, required this.onClose, this.onAdd, this.busy = false});

  final String title, line;
  final VoidCallback onClose;
  final VoidCallback? onAdd;
  final bool busy;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: AppColors.background,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: AppSpacing.sm),
        Container(
          width: 36,
          height: 4,
          decoration: BoxDecoration(color: AppColors.textHint.withValues(alpha: 0.6), borderRadius: AppRadii.pillAll),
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
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 18, height: 1.25, fontWeight: FontWeight.w800),
                    ),
                    Text(
                      line,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, height: 1.4, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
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
      ],
    ),
  );
}

/// What is on now in two lines, with what can be done about it: all that shows while the sheet is low.
class _Now extends StatelessWidget {
  const _Now({required this.face, required this.onDo, this.onOpen});

  final NowFace face;
  final ValueChanged<FaceDo> onDo;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final f = face, urgent = f.late || f.lacks, tint = urgent ? AppColors.warningText : AppColors.primary;
    final line = f.late ? f.hint : (f.line?.isNotEmpty ?? false ? f.line : f.hint);
    final first = f.actions.where((a) => a.act != FaceDo.ask).take(2).toList();
    final act = first.isEmpty ? f.actions.take(1).toList() : first;
    Widget button(FaceAction a, bool filled) => IconButton(
      tooltip: a.label,
      onPressed: () {
        HapticFeedback.selectionClick();
        onDo(a.act);
      },
      style: IconButton.styleFrom(
        backgroundColor: filled ? AppColors.primary : AppColors.primary.withValues(alpha: 0.12),
        foregroundColor: filled ? AppColors.onPrimary : AppColors.primary,
        shape: RoundedRectangleBorder(borderRadius: AppRadii.mdAll),
      ),
      icon: Icon(a.icon, size: 19),
    );
    return Material(
      color: AppColors.primary.withValues(alpha: 0.09),
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.lgAll,
        side: BorderSide(color: AppColors.primary.withValues(alpha: 0.22)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.sm, AppSpacing.md),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(color: tint, borderRadius: AppRadii.mdAll),
                    child: Icon(f.icon, size: 20, color: AppColors.onPrimary),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: SwapFade(
                      alignment: AlignmentDirectional.centerStart,
                      child: Column(
                        key: ValueKey('${f.kicker} ${f.title} $line'),
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            f.kicker,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11, height: 1.3, fontWeight: FontWeight.w800, letterSpacing: 0.4, color: tint),
                          ),
                          Text(
                            f.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 15.5, height: 1.25, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
                          ),
                          if (line != null)
                            Text(
                              line,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12.5, height: 1.4, color: AppColors.textSecondary),
                            ),
                        ],
                      ),
                    ),
                  ),
                  for (final (i, a) in act.indexed) ...[const SizedBox(width: 6), button(a, i == 0)],
                ],
              ),
            ),
            if (f.part case final part?)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: LinearProgressIndicator(value: part, minHeight: 3, backgroundColor: Colors.transparent, color: AppColors.primary),
              ),
          ],
        ),
      ),
    );
  }
}

/// What the trip has cost so far; nothing while nothing was entered.
class _Money extends StatelessWidget {
  const _Money({required this.trip, required this.onTap});

  final String trip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: TripMoney.instance.purses,
    builder: (context, all, _) {
      final p = all[trip];
      if (p == null || p.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: AppSpacing.sm),
        child: _Fold(
          icon: Iconsax.wallet_3,
          title: '${rupees(p.mine)} spent',
          line: p.budget == null ? 'Your part of this trip' : 'of ${rupees(p.budget!)}',
          onTap: onTap,
        ),
      );
    },
  );
}

/// One quiet line that opens what is under it, or leads on.
class _Fold extends StatelessWidget {
  const _Fold({required this.icon, required this.title, required this.line, required this.onTap, this.open});

  final IconData icon;
  final String title, line;
  final VoidCallback onTap;

  /// Null: it leads to another page.
  final bool? open;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    expanded: open,
    child: TripCard(
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Row(
            children: [
              IconDisc(icon, color: AppColors.textSecondary, size: 36),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14.5, height: 1.3, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                    ),
                    Text(line, style: TextStyle(fontSize: 12.5, height: 1.4, color: AppColors.textSecondary)),
                  ],
                ),
              ),
              AnimatedRotation(
                turns: open ?? false ? 0.5 : 0,
                duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.medium,
                child: Icon(open == null ? Iconsax.arrow_right_3 : Iconsax.arrow_down_1, size: 18, color: AppColors.textSecondary),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// One thing that can be done next, as a row.
class _Offer extends StatelessWidget {
  const _Offer({required this.icon, required this.color, required this.title, required this.line, required this.onTap, this.busy = false});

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
