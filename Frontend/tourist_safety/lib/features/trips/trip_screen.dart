import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/routes.dart';
import '../../app/shell/saarthi_top_bar.dart';
import '../../app/theme/tokens.dart';
import '../../app/tour/spots.dart';
import '../../app/tour/tour.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/presentation.dart';
import '../../utils/app_colors.dart';
import '../ai/assistant/chat_cards.dart' show cardIcon;
import '../map/way_on_map.dart';
import '../me/me_question.dart';
import '../reminders/place_reminders.dart' show ReminderReach;
import '../reminders/reminders_screen.dart' show ReminderPlace, showReminderSheet;
import 'day_groups.dart';
import 'rail.dart';
import 'rail_card.dart';
import 'trip_api.dart';
import 'trip_editor.dart';
import 'trip_next_up.dart';
import 'trip_now.dart';
import 'trip_marks.dart';
import 'trip_plan.dart';
import 'trip_widgets.dart';

/// The trip (`/trip`): every leg with how it is travelled, every stay and visit, day by day, with what needs
/// a look on top. Import from tickets and plans, or add by hand; Saarthi's changes arrive as previews.
class TripScreen extends StatefulWidget {
  const TripScreen({super.key, this.tab = false});

  /// Shown as the Trip tab of the main shell: the floating top bar, no back button, and what is on now above the
  /// whole plan.
  final bool tab;

  @override
  State<TripScreen> createState() => _TripScreenState();
}

class _TripScreenState extends State<TripScreen> {
  final _api = TripApi.instance;
  TripView? _view;
  bool _loading = true;
  String? _error;
  bool _saving = false;

  /// The days behind stay closed while the trip goes on, until they are asked for.
  bool _showEarlier = false;

  @override
  void initState() {
    super.initState();
    _api.changed.addListener(_reload);
    unawaited(_start());
  }

  @override
  void dispose() {
    _api.changed.removeListener(_reload);
    super.dispose();
  }

  Future<void> _start() async {
    final kept = await _api.kept();
    if (mounted && kept != null && _view == null) setState(() => _view = kept);
    await _load();
  }

  Future<void> _reload() async {
    final kept = await _api.kept(asNow: _view?.keptAt == null); // what was tapped shows at once, the server's answer after it
    if (mounted && kept != null && _view != null) setState(() => _view = kept);
    await _load();
  }

  void _mark(TripItem it, TripMark? mark) => unawaited(TripMarks.instance.set(context, it, mark));

  Future<void> _load({bool again = true}) async {
    try {
      final v = await _api.get();
      if (!mounted) return;
      setState(() {
        _view = v;
        _error = null;
        _loading = false;
      });
      // Guide tips are written after the first answer: one more look a little later.
      if (v.tipsPending && again) {
        await Future<void>.delayed(const Duration(seconds: 8));
        if (mounted) await _load(again: false);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _view == null ? 'Your trip could not be loaded. Check the internet and try again.' : null;
      });
    }
  }

  Future<void> _commit(TripPlan plan, String done) async {
    final v = _view;
    if (v == null || _saving) return;
    setState(() => _saving = true);
    try {
      final saved = await _api.save(plan, rev: v.plan.rev);
      if (!mounted) return;
      setState(() => _view = saved);
      _snack(saved.missing.isEmpty ? done : '$done. Not found on the map: ${saved.missing.join(', ')}');
    } on TripConflict {
      await _load(again: false);
      _snack('Your trip changed elsewhere. This is the latest; make the change again.');
    } catch (e) {
      _snack('Could not save. Check the internet and try again.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _snack(String text) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));

  // ------------------------------------------------------------------------------------- editing

  Future<void> _edit({TripItem? item, ItemKind? kind, TripItem? seed}) async {
    final v = _view;
    if (v == null) return;
    final result = await Navigator.of(context).push<TripItem>(
      MaterialPageRoute(builder: (_) => TripItemEditor(item: item, kind: kind, seed: seed, plan: v.plan), fullscreenDialog: true),
    );
    if (result == null) return;
    final items = [...v.plan.items];
    final at = items.indexWhere((i) => i.id == result.id);
    if (at >= 0) {
      items[at] = result;
    } else {
      items.add(result);
    }
    await _commit(v.plan.withItems(items), at >= 0 ? 'Saved' : 'Added to your trip');
  }

  Future<void> _remove(TripItem item) async {
    final v = _view;
    if (v == null) return;
    final ok = await confirmAction(
      context,
      title: 'Remove from the trip?',
      message: item.locked ? '${item.label} came from a ticket. Removing it here does not cancel the booking.' : item.label,
      confirmLabel: 'Remove',
      destructive: true,
      icon: Iconsax.trash,
    );
    if (!ok) return;
    await _commit(v.plan.withItems([for (final i in v.plan.items) if (i.id != item.id) i]), 'Removed');
  }

  Future<void> _addMenu() async {
    final pick = await showQuickCard<String>(context, builder: (ctx) => const _AddMenu());
    if (!mounted || pick == null) return;
    switch (pick) {
      case 'import':
        await context.push(Routes.tripImport);
      case 'travel':
        await _edit(kind: ItemKind.travel);
      case 'stay':
        await _edit(kind: ItemKind.stay);
      case 'visit':
        await _edit(kind: ItemKind.visit);
    }
  }

  // ----------------------------------------------------------------------------------- suggestions

  Future<void> _onSuggestion(TripSuggestion s) async {
    final a = s.action ?? const {};
    if (a['kind'] == 'rail') return showRailTicket(context, '${a['item']}');
    final item = _view?.plan.items.where((i) => i.id == s.item).firstOrNull;
    final label = switch (a['kind']) {
      'add_stay' => 'Add a stay',
      'swap' => 'Swap to ${a['name']}',
      'edit' => 'Change it',
      'zone' => 'See the area',
      _ => null,
    };
    final go = await showQuickCard<bool>(
      context,
      builder: (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconDisc(cardIcon(s.icon), color: s.warn ? AppColors.warningText : AppColors.primary, size: 42),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Text(s.title, style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              ),
            ],
          ),
          if (s.line.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            Text(s.line, style: TextStyle(fontSize: 14, height: 1.4, color: AppColors.textSecondary)),
          ],
          if (item != null) ...[
            const SizedBox(height: AppSpacing.md),
            PointLine(icon: item.icon, text: item.label),
          ],
          if (label != null) ...[
            const SizedBox(height: AppSpacing.lg),
            SizedBox(
              width: double.infinity,
              child: FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(label)),
            ),
          ],
        ],
      ),
    );
    if (go != true || !mounted) return;
    switch (a['kind']) {
      case 'add_stay':
        await _edit(
          kind: ItemKind.stay,
          seed: TripItem(
            id: '',
            kind: ItemKind.stay,
            place: TripSpot(name: '', city: a['city'] as String?),
            start: a['start'] as String?,
            end: a['end'] as String?,
          ),
        );
      case 'swap' when item != null:
        final spot = TripSpot(
          name: '${a['name']}',
          lat: (a['lat'] as num?)?.toDouble(),
          lng: (a['lng'] as num?)?.toDouble(),
          placeId: (a['place_id'] as num?)?.toInt(),
          cityId: (a['city_id'] as num?)?.toInt(),
          city: item.place?.city,
        );
        final v = _view!;
        await _commit(
          v.plan.withItems([for (final i in v.plan.items) i.id == item.id ? i.copyWith(place: spot) : i]),
          'Swapped to ${spot.name}',
        );
      case 'edit' when item != null:
        await _edit(item: item);
      case 'zone':
        await context.push(Routes.zone((a['zone_id'] as num).toInt()));
    }
  }

  // ------------------------------------------------------------------------------------ item sheet

  Future<void> _open(TripItem item) async {
    final sugg = _view?.forItem(item.id) ?? const <TripSuggestion>[];
    final act = await showQuickCard<String>(context, builder: (ctx) => TripItemSheet(item: item, suggestions: sugg, rail: _view?.rail[item.id]));
    if (!mounted || act == null) return;
    if (act == 'edit') await _edit(item: _view?.plan.items.where((i) => i.id == item.id).firstOrNull ?? item); // a check may have changed it
    if (act == 'remove') await _remove(item);
    if (act.startsWith('m:') && mounted) _mark(item, TripMark.values.asNameMap()[act.substring(2)]);
    if (act.startsWith('s:')) {
      final s = sugg.elementAtOrNull(int.parse(act.substring(2)));
      if (s != null) await _onSuggestion(s);
    }
  }

  // ------------------------------------------------------------------------------------------ build

  /// Below the floating top bar (the tab only).
  double _barClearance(BuildContext context) =>
      widget.tab ? MediaQuery.paddingOf(context).top + AppBars.gap + AppBars.topHeight + AppSpacing.md : AppSpacing.sm;

  @override
  Widget build(BuildContext context) {
    final v = _view;
    final content = v == null
        ? Center(
            child: _loading
                ? const CircularProgressIndicator()
                : _Message(icon: Iconsax.cloud_cross, text: _error ?? 'Nothing here yet', onRetry: _load),
          )
        : RefreshIndicator(
            edgeOffset: widget.tab ? _barClearance(context) : 0,
            onRefresh: () => _load(again: false),
            child: v.plan.isEmpty
                ? _Empty(onPick: _addMenuPick, top: widget.tab ? _barClearance(context) : 0)
                : _body(v),
          );
    if (widget.tab) {
      return Scaffold(
        backgroundColor: AppColors.background,
        body: Stack(
          children: [
            Positioned.fill(child: content),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SaarthiTopBar(
                title: v?.plan.title ?? 'Your trip',
                icon: Iconsax.routing_2,
                compactStatus: true,
                actions: [
                  if (_saving)
                    const Padding(padding: EdgeInsets.all(14), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))),
                  TourSpot(
                    Spots.tickets,
                    ready: v != null && !v.plan.isEmpty,
                    child: IconButton(
                      tooltip: 'Import tickets and plans',
                      onPressed: () => context.push(Routes.tripImport),
                      icon: const Icon(Iconsax.document_upload),
                    ),
                  ),
                  if (v != null && !v.plan.isEmpty)
                    IconButton(tooltip: 'Add to the trip', onPressed: _addMenu, icon: const Icon(Iconsax.add_circle)),
                ],
              ),
            ),
          ],
        ),
      );
    }
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text(v?.plan.title ?? 'Your trip'),
        actions: [
          IconButton(
            tooltip: 'Import tickets and plans',
            onPressed: () => context.push(Routes.tripImport),
            icon: const Icon(Iconsax.document_upload),
          ),
        ],
        bottom: _saving
            ? const PreferredSize(preferredSize: Size.fromHeight(2), child: LinearProgressIndicator(minHeight: 2))
            : null,
      ),
      floatingActionButton: v == null || v.plan.isEmpty
          ? null
          : FloatingActionButton.extended(
              onPressed: _addMenu,
              icon: const Icon(Iconsax.add),
              label: const Text('Add'),
            ),
      body: content,
    );
  }

  void _addMenuPick(String pick) {
    switch (pick) {
      case 'import':
        context.push(Routes.tripImport);
      case 'travel':
        unawaited(_edit(kind: ItemKind.travel));
      case 'stay':
        unawaited(_edit(kind: ItemKind.stay));
      default:
        unawaited(_edit(kind: ItemKind.visit));
    }
  }

  /// What needs a look, three rows at most and the rest on a card.
  List<Widget> _look(List<TripSuggestion> warn) => [
    if (warn.isNotEmpty) ...[
      const SizedBox(height: AppSpacing.lg),
      _Section(icon: Iconsax.flag, title: 'Needs a look', count: warn.length),
      for (final x in warn.take(3)) SuggestionRow(s: x, onTap: () => _onSuggestion(x)),
      if (warn.length > 3)
        DetailsLink(
          label: 'View all ${warn.length}',
          onTap: () => showQuickCard<void>(
            context,
            builder: (ctx) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final x in warn)
                  SuggestionRow(
                    s: x,
                    onTap: () {
                      Navigator.pop(ctx);
                      unawaited(_onSuggestion(x));
                    },
                  ),
              ],
            ),
          ),
        ),
    ],
  ];

  List<Widget> _day(TripView v, DateTime? day, List<TripItem> items, {DateTime? now}) => [
    const SizedBox(height: AppSpacing.lg),
    _DayHeader(day: day, items: items),
    for (final (i, it) in items.indexed)
      Padding(
        padding: const EdgeInsets.only(top: AppSpacing.sm),
        child: Opacity(
          // What is already behind today steps back.
          opacity: now != null && isOver(it, now) ? 0.55 : 1,
          child: TourSpot(
            Spots.tripItem,
            ready: widget.tab && i == 0,
            child: TripItemCard(
              item: it,
              suggestions: [for (final x in v.forItem(it.id)) if (!x.warn) x],
              onTap: () => _open(it),
              onSuggestion: _onSuggestion,
              onMark: canMark(it, DateTime.now()) ? (m) => _mark(it, m) : null,
            ),
          ),
        ),
      ),
  ];

  /// Read the way somebody on the trip reads it: what is on now, the rest of today, what comes, and at the end what
  /// is over and the trip in numbers.
  Widget _body(TripView v) {
    final s = v.summary;
    final from = tripDay(s['from'] as String?), to = tripDay(s['to'] as String?);
    final cities = [for (final c in (s['cities'] as List? ?? const [])) '$c'];
    final now = DateTime.now();
    final days = groupDays(v.plan.byDay(), now);
    final past = {for (final (_, items) in days.earlier) for (final it in items) it.id};
    final todays = {for (final it in days.today) it.id};
    final warn = [for (final x in v.suggestions) if (x.warn && !past.contains(x.item)) x];
    final warnToday = [for (final x in warn) if (todays.contains(x.item)) x];
    final warnLater = [for (final x in warn) if (!todays.contains(x.item)) x];

    // The tab's top card shows what is on, or what comes next when nothing is: not the same thing twice.
    final on = widget.tab ? itemOnNow(v.plan.items, now) : null;
    final next = widget.tab && on == null ? null : nextItem(v.plan.items, now, after: on);
    final nextUp = [
      if (next != null) ...[
        const SizedBox(height: AppSpacing.md),
        TripNextUp(item: next, onOpen: () => unawaited(_open(next))),
      ],
    ];
    final whole = [
      if (from != null)
        Text(
          from == to || to == null ? dayText(from) : '${dayText(from)} to ${dayText(to)}',
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
        ),
      if (cities.isNotEmpty) ...[
        const SizedBox(height: 2),
        Text(
          cities.join('  ·  '),
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, height: 1.3),
        ),
      ],
    ];
    final today = [
      if (days.underWay) ...[
        ...nextUp,
        ..._look(warnToday),
        if (days.today.isNotEmpty)
          ..._day(v, DateUtils.dateOnly(now), days.today, now: now)
        else ...[
          const SizedBox(height: AppSpacing.lg),
          _DayHeader(day: DateUtils.dateOnly(now), items: const []),
          _FreeDay(onAdd: () => unawaited(_addMenu())),
        ],
      ],
    ];
    return ListView(
      padding: EdgeInsets.fromLTRB(AppSpacing.lg, _barClearance(context), AppSpacing.lg, AppBars.bottomSpace(MediaQuery.paddingOf(context)) + AppSpacing.md),
      children: [
        if (v.keptAt != null)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: PointLine(icon: Iconsax.cloud_cross, text: 'Offline: as it was ${whenText(wireTime(v.keptAt!))}'),
          ),
        if (widget.tab) const OpenQuestion(padding: EdgeInsets.only(bottom: AppSpacing.md)),
        if (widget.tab) TourSpot(Spots.today, child: TripNowSection(plan: v.plan, today: today)) else ...today,
        if (days.underWay) ...[
          if (days.coming.isNotEmpty || warnLater.isNotEmpty) const _PartTitle('Coming up'),
          ..._look(warnLater),
        ] else ...[
          if (widget.tab && !days.over) const _PartTitle('Your whole trip'),
          ...whole,
          ...nextUp,
          ..._look(warn),
        ],
        for (final (day, items) in days.coming) ..._day(v, day, items),
        if (days.over)
          for (final (day, items) in days.earlier) ..._day(v, day, items),
        if (days.anyDay.isNotEmpty) ..._day(v, null, days.anyDay),
        if (days.earlier.isNotEmpty && !days.over) ...[
          const SizedBox(height: AppSpacing.lg),
          _EarlierTile(
            days: days.earlier,
            open: _showEarlier,
            onTap: () => setState(() => _showEarlier = !_showEarlier),
          ),
          if (_showEarlier)
            for (final (day, items) in days.earlier.reversed) ..._day(v, day, items),
        ],
        if (days.underWay) ...[const _PartTitle('Your whole trip'), ...whole, const SizedBox(height: AppSpacing.md)] else
          const SizedBox(height: AppSpacing.xl),
        GlanceGrid([
          Glance(Iconsax.calendar_1, 'Days', '${s['days'] ?? 0}'),
          Glance(Iconsax.routing_2, 'Journeys', '${s['legs'] ?? 0}'),
          Glance(Icons.hotel_outlined, 'Nights booked', '${s['nights'] ?? 0}'),
          Glance(Iconsax.location, 'Places', '${s['visits'] ?? 0}'),
        ]),
      ],
    );
  }
}

/// Begins a part of the page: what comes, the whole trip.
class _PartTitle extends StatelessWidget {
  const _PartTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.xl, bottom: AppSpacing.xs),
    child: Text(text, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, height: 1.2)),
  );
}

class _Section extends StatelessWidget {
  const _Section({required this.icon, required this.title, this.count});

  final IconData icon;
  final String title;
  final int? count;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.xs),
    child: Row(
      children: [
        Icon(icon, size: 16, color: AppColors.warningText),
        const SizedBox(width: AppSpacing.xs),
        Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
        if (count != null) ...[
          const SizedBox(width: AppSpacing.xs),
          TripChip('$count', color: AppColors.warningText),
        ],
      ],
    ),
  );
}

class _DayHeader extends StatelessWidget {
  const _DayHeader({required this.day, required this.items});

  final DateTime? day;
  final List<TripItem> items;

  @override
  Widget build(BuildContext context) {
    final city = items.map((i) => i.spot?.city).whereType<String>().lastOrNull;
    final today = DateUtils.dateOnly(DateTime.now());
    final tag = day == null
        ? null
        : day == today
        ? 'Today'
        : day == today.add(const Duration(days: 1))
        ? 'Tomorrow'
        : null;
    return Row(
      children: [
        Container(
          width: 4,
          height: 18,
          decoration: BoxDecoration(color: AppColors.primary, borderRadius: AppRadii.pillAll),
        ),
        const SizedBox(width: AppSpacing.sm),
        Text(
          day == null ? 'No date yet' : dayText(day!),
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        if (tag != null) ...[const SizedBox(width: AppSpacing.sm), TripChip(tag, color: AppColors.primary)],
        const Spacer(),
        if (city != null)
          Text(city, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.textSecondary)),
      ],
    );
  }
}

/// The days behind in one line; a tap opens them, the newest first.
class _EarlierTile extends StatelessWidget {
  const _EarlierTile({required this.days, required this.open, required this.onTap});

  final List<(DateTime, List<TripItem>)> days;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final n = days.fold(0, (sum, d) => sum + d.$2.length);
    int marked(TripMark m) => days.fold(0, (sum, d) => sum + d.$2.where((i) => i.mark == m).length);
    final done = marked(TripMark.done), skipped = marked(TripMark.skipped);
    final what = done + skipped == 0 ? '$n ${n == 1 ? 'thing' : 'things'}' : [if (done > 0) '$done done', if (skipped > 0) '$skipped skipped'].join(', ');
    return Material(
      color: scheme.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.lgAll,
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Row(
            children: [
              IconDisc(Iconsax.clock, color: AppColors.textSecondary, size: 36),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Earlier', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                    Text(
                      '${days.length == 1 ? dayText(days.single.$1) : '${days.length} days'}  ·  $what',
                      style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),
              AnimatedRotation(
                turns: open ? 0.5 : 0,
                duration: const Duration(milliseconds: 180),
                child: Icon(Iconsax.arrow_down_1, size: 18, color: AppColors.textSecondary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Today has nothing in the plan while the trip goes on.
class _FreeDay extends StatelessWidget {
  const _FreeDay({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text('Nothing planned today', style: TextStyle(fontSize: 14, color: AppColors.textSecondary)),
      ),
      TextButton.icon(onPressed: onAdd, icon: const Icon(Iconsax.add, size: 18), label: const Text('Add')),
    ],
  );
}

class _Empty extends StatelessWidget {
  const _Empty({required this.onPick, this.top = 0});

  final ValueChanged<String> onPick;
  final double top;

  @override
  Widget build(BuildContext context) => ListView(
    padding: EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.lg + top, AppSpacing.lg, AppBars.bottomSpace(MediaQuery.paddingOf(context)) + AppSpacing.md),
    children: [
      const SizedBox(height: AppSpacing.lg),
      TourSpot(
        Spots.noTrip,
        child: Column(
          children: [
            const IconDisc(Iconsax.routing_2, size: 64),
            const SizedBox(height: AppSpacing.md),
            const Text('Plan your trip', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Share your tickets and plans, or add by hand',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, color: AppColors.textSecondary),
            ),
          ],
        ),
      ),
      const SizedBox(height: AppSpacing.xl),
      _AddMenu(inline: true, onPick: onPick),
    ],
  );
}

/// The ways to add: import (tickets, photos, voice, text), or a journey, a stay or a place by hand.
class _AddMenu extends StatelessWidget {
  const _AddMenu({this.inline = false, this.onPick});

  final bool inline;
  final ValueChanged<String>? onPick;

  @override
  Widget build(BuildContext context) {
    void pick(String v) => onPick != null ? onPick!(v) : Navigator.pop(context, v);
    Widget tile(String key, IconData icon, String title, String line, {bool big = false}) {
      final scheme = Theme.of(context).colorScheme;
      return Material(
        color: big ? AppColors.primary.withValues(alpha: 0.10) : scheme.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.lgAll,
          side: BorderSide(color: big ? AppColors.primary.withValues(alpha: 0.3) : scheme.outlineVariant.withValues(alpha: 0.5)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => pick(key),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Row(
              children: [
                IconDisc(icon, size: big ? 44 : 38),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: TextStyle(fontSize: big ? 16 : 15, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text(line, style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
                    ],
                  ),
                ),
                Icon(Iconsax.arrow_right_3, size: 16, color: AppColors.textSecondary),
              ],
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!inline) ...[
          const Text('Add to your trip', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: AppSpacing.md),
        ],
        tile('import', Iconsax.document_upload, 'Import tickets and plans', 'PDF, screenshots, photos, a message or your voice',
            big: true),
        const SizedBox(height: AppSpacing.sm),
        tile('travel', Iconsax.routing_2, 'A journey', 'Train, bus, flight, your own car or bike, a cab'),
        const SizedBox(height: AppSpacing.sm),
        tile('stay', Icons.hotel_outlined, 'A stay', 'Hotel, homestay, a friend\'s place'),
        const SizedBox(height: AppSpacing.sm),
        tile('visit', Iconsax.location, 'A place to see', 'Search, pick on the map, or from the city guide'),
      ],
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.text, required this.onRetry});

  final IconData icon;
  final String text;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(AppSpacing.xl),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconDisc(icon, size: 56, color: AppColors.textSecondary),
        const SizedBox(height: AppSpacing.md),
        Text(text, textAlign: TextAlign.center, style: TextStyle(color: AppColors.textSecondary)),
        const SizedBox(height: AppSpacing.md),
        FilledButton.tonal(onPressed: onRetry, child: const Text('Try again')),
      ],
    ),
  );
}

/// An item's details, its suggestions and what can be done with it.
class TripItemSheet extends StatefulWidget {
  const TripItemSheet({super.key, required this.item, required this.suggestions, this.rail});

  final TripItem item;
  final List<TripSuggestion> suggestions;

  /// Its train ticket, while the journey is ahead.
  final RailTicket? rail;

  @override
  State<TripItemSheet> createState() => _TripItemSheetState();
}

class _TripItemSheetState extends State<TripItemSheet> {
  late TripItem _item = widget.item;
  late RailTicket? _rail = widget.rail;

  /// Still to get off: a train or a bus that has not arrived.
  bool get _rides {
    final it = _item, end = itemEnd(it);
    return (it.mode == TravelMode.train || it.mode == TravelMode.bus) && (it.to?.placed ?? false) && end != null && end.isAfter(DateTime.now());
  }

  @override
  Widget build(BuildContext context) {
    final item = _item, spot = item.spot;
    // The ticket below says it better than its hint.
    bool said(TripSuggestion s) => _rail != null && s.kind == 'ticket';
    final suggestions = widget.suggestions;
    final a = clockText(item.actualStart), b = clockText(item.actualEnd);
    final rows = <Glance>[
      if (item.mark case final mark?)
        Glance(markIcon(mark), item.by == 'saarthi' ? 'Noticed by Saarthi' : 'Marked by you', [
          switch (mark) { TripMark.done => 'Done', TripMark.skipped => 'Skipped', TripMark.missed => 'Missed' },
          if (a.isNotEmpty && b.isNotEmpty) '$a to $b' else if (b.isNotEmpty) 'at $b',
        ].join('\n'), wide: true),
      if (item.kind == ItemKind.travel) ...[
        Glance(Iconsax.export_1, 'Leaves', [whenText(item.start), ?item.from?.name].where((x) => x.isNotEmpty).join('\n'),
            wide: true),
        Glance(Iconsax.import_1, 'Arrives', [whenText(item.end), ?item.to?.name].where((x) => x.isNotEmpty).join('\n'),
            wide: true),
        if (item.mode != null) Glance(item.mode!.icon, 'Travel by', item.mode!.label),
        if (durationText(item.start, item.end) != null) Glance(Icons.timelapse_rounded, 'Takes', durationText(item.start, item.end)!),
      ] else ...[
        if (item.start != null)
          Glance(Iconsax.calendar_1, item.kind == ItemKind.stay ? 'Check-in' : 'When', whenText(item.start), wide: true),
        if (item.end != null)
          Glance(Iconsax.calendar_tick, item.kind == ItemKind.stay ? 'Check-out' : 'Until', whenText(item.end), wide: true),
      ],
      if (item.seat != null) Glance(Icons.event_seat_outlined, 'Seat', item.seat!),
      if (item.ref != null) Glance(Icons.confirmation_number_outlined, 'Booking', item.ref!),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            IconDisc(item.icon, color: kindColor(item.kind), size: 44),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Text(item.label, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, height: 1.25)),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        if (rows.isNotEmpty) GlanceGrid(rows),
        if (item.notes != null && item.notes!.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.md),
          InlineExpand(text: item.notes!, collapsedLines: 3),
        ],
        if (_rail != null) ...[
          const SizedBox(height: AppSpacing.md),
          RailCard(
            item: item,
            ticket: _rail!,
            onChanged: (v) => setState(() {
              _item = v.plan.items.where((i) => i.id == item.id).firstOrNull ?? item;
              _rail = v.rail[item.id] ?? _rail;
            }),
          ),
        ],
        if (suggestions.any((s) => !said(s))) ...[
          const SizedBox(height: AppSpacing.md),
          for (final (i, s) in suggestions.indexed)
            if (!said(s)) SuggestionRow(s: s, onTap: () => Navigator.pop(context, 's:$i')),
        ],
        const SizedBox(height: AppSpacing.lg),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            if (item.mark != null)
              FilledButton.tonalIcon(
                onPressed: () => Navigator.pop(context, 'm:open'),
                icon: const Icon(Iconsax.undo, size: 16),
                label: const Text('Open again'),
              )
            else if (canMark(item, DateTime.now())) ...[
              FilledButton.icon(
                onPressed: () => Navigator.pop(context, 'm:done'),
                icon: const Icon(Iconsax.tick_circle, size: 16),
                label: const Text('Done'),
              ),
              FilledButton.tonalIcon(
                onPressed: () => Navigator.pop(context, 'm:skipped'),
                icon: const Icon(Iconsax.next, size: 16),
                label: const Text('Skip'),
              ),
            ],
            FilledButton.tonalIcon(
              onPressed: () => Navigator.pop(context, 'edit'),
              icon: const Icon(Iconsax.edit_2, size: 16),
              label: const Text('Change'),
            ),
            if (spot?.placeId != null && spot?.cityId != null)
              FilledButton.tonalIcon(
                onPressed: () {
                  Navigator.pop(context);
                  context.push(Routes.guidePlace(spot!.cityId!, spot.placeId!));
                },
                icon: const Icon(Iconsax.book_1, size: 16),
                label: const Text('In the guide'),
              ),
            if (spot != null && spot.placed)
              OutlinedButton.icon(
                onPressed: () => WayOnMap.show(
                  context,
                  spot.name,
                  lat: spot.lat,
                  lng: spot.lng,
                  googleId: spot.gplace,
                  address: spot.address,
                  city: spot.city,
                ),
                icon: const Icon(Iconsax.direct_right, size: 16),
                label: const Text('Directions'),
              ),
            if (_rides)
              OutlinedButton.icon(
                onPressed: () => showReminderSheet(
                  context,
                  note: 'Get off at ${item.to!.name}',
                  place: ReminderPlace(item.to!.name, item.to!.lat!, item.to!.lng!, city: true),
                  reach: ReminderReach.city,
                  alarm: true,
                ),
                icon: const Icon(Icons.alarm_rounded, size: 16),
                label: const Text('Wake me before'),
              ),
            TextButton.icon(
              onPressed: () => Navigator.pop(context, 'remove'),
              style: TextButton.styleFrom(foregroundColor: AppColors.errorText),
              icon: const Icon(Iconsax.trash, size: 16),
              label: const Text('Remove'),
            ),
          ],
        ),
      ],
    );
  }
}
