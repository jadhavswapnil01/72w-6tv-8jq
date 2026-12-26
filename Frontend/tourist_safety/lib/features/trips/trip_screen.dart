// lib/features/trips/trip_screen.dart
//
// The Trip tab, in the order of the day: what is on, today, tonight, what comes as one line per day, what is behind closed at the end.
// What goes where decides trip_sections.dart; what the card on top says, now_faces.dart.
import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/routes.dart';
import '../../app/shell/saarthi_top_bar.dart';
import '../../app/shell/shell_tabs.dart';
import '../../app/shell/tab_activity.dart';
import '../../app/theme/tokens.dart';
import '../../app/tour/spots.dart';
import '../../app/tour/tour.dart';
import '../../core/location/location_service.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/motion.dart';
import '../../core/ui/presentation.dart';
import '../../main_screen.dart' show MainShell;
import '../../utils/app_colors.dart';
import '../../widgets/app_feedback.dart';
import '../../widgets/loading_skeleton.dart';
import '../ai/assistant/assistant_screen.dart';
import '../ai/assistant/chat_cards.dart' show cardIcon;
import '../best_plans/plan_parts.dart' show PlansDoor;
import '../me/how_sheet.dart';
import '../me/me_question.dart';
import '../me/me_state.dart';
import '../me/me_store.dart';
import '../photo_ideas/ideas_sheet.dart';
import '../plans/day_plan.dart' show DayCard, daysOf;
import '../plans/day_plan_editor.dart';
import 'day_line.dart';
import 'memories_tab.dart';
import 'money_tab.dart';
import 'move_sheet.dart';
import 'now_faces.dart';
import 'plan_day_page.dart';
import 'plan_row.dart';
import 'rail_card.dart';
import 'replan_sheet.dart';
import 'shift_sheet.dart';
import 'tickets_tab.dart';
import 'today_list.dart';
import 'trip_api.dart';
import 'trip_around.dart';
import 'trip_changes.dart';
import 'trip_day.dart';
import 'trip_editor.dart';
import 'trip_header.dart';
import 'trip_item_sheet.dart';
import 'trip_marks.dart';
import 'trip_money.dart';
import 'trip_next_up.dart' show isOver;
import 'trip_parts.dart';
import 'trip_plan.dart';
import 'trip_sections.dart';
import 'trip_towns.dart';
import 'trip_widgets.dart';
import 'trips_list.dart';
import '../reminders/place_reminders.dart' show PlaceReminders;

class TripScreen extends StatefulWidget {
  const TripScreen({super.key, this.clock});

  /// For drawings.
  final DateTime Function()? clock;

  @override
  State<TripScreen> createState() => _TripScreenState();
}

class _TripScreenState extends State<TripScreen> {
  final _api = TripApi.instance, _changes = TripChanges.instance;
  final _scroll = ScrollController();
  final _tab = TabActivity(tab: ShellTabs.trip, current: MainShell.currentTab);
  TripView? _view;

  /// Their own change while it is on its way ([TripApi.ahead]).
  TripPlan? _ahead;

  TripView? get _shown => switch ((_view, _ahead)) {
    (final v?, final p?) => v.withPlan(p),
    (final v, _) => v,
  };
  bool _loading = true, _saving = false;
  String? _error;

  /// Another trip of theirs than the one this day belongs to.
  String? _picked;

  /// Days that were opened or closed by hand; the others are as the sections say.
  final _days = <DateTime?, bool>{};
  bool _earlier = false;
  final _keys = <DateTime?, GlobalKey>{};
  TripPart _part = TripPart.plan;
  DateTime? _left;

  /// The words of the page ("in 20 min") move with the clock while it is looked at.
  Timer? _minute;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _api.changed.addListener(_reload);
    _api.ahead.addListener(_onAhead);
    _tab.addListener(_onTab);
    Tour.showing.addListener(_onTour);
    askedTripPart.addListener(_onAsked);
    PlaceReminders.instance.state.addListener(_onAlarms);
    unawaited(PlaceReminders.instance.load());
    if (askedTripPart.value case final p?) {
      _part = p;
      askedTripPart.value = null;
    }
    unawaited(TripMoney.instance.ready());
    _onTab();
    unawaited(_start());
  }

  @override
  void dispose() {
    _api.changed.removeListener(_reload);
    _api.ahead.removeListener(_onAhead);
    _tab.dispose();
    Tour.showing.removeListener(_onTour);
    askedTripPart.removeListener(_onAsked);
    PlaceReminders.instance.state.removeListener(_onAlarms);
    _minute?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  /// "Wake me" says when its alarm is on.
  void _onAlarms() {
    if (_tab.value && mounted && _view != null) setState(() {});
  }

  void _onAsked() {
    final part = askedTripPart.value;
    if (part == null || !mounted) return;
    askedTripPart.value = null;
    setState(() => _part = part);
  }

  /// The tour points at things of the plan.
  void _onTour() {
    if (Tour.showing.value && _part != TripPart.plan && mounted) setState(() => _part = TripPart.plan);
  }

  void _onTab() {
    // Back after a while: the plan again, not the part they looked at then.
    if (!_tab.value) {
      _left ??= DateTime.now();
    } else {
      if (_left != null && DateTime.now().difference(_left!) > const Duration(minutes: 10)) _part = TripPart.plan;
      _left = null;
    }
    _minute?.cancel();
    _minute = _tab.value ? Timer.periodic(const Duration(minutes: 1), (_) => setState(() {})) : null;
    if (_tab.value && mounted && _view != null) setState(() {});
  }

  Future<void> _start() async {
    final kept = await _api.kept();
    if (mounted && kept != null && _view == null) setState(() => _view = kept);
    await _load();
  }

  Future<void> _reload() async {
    final kept = await _api.kept(asNow: _view?.keptAt == null); // what was tapped shows at once, the server's answer after it
    if (mounted && kept != null && _view != null) _still(() => _view = kept);
    await _load();
  }

  Future<void> _onAhead() async {
    if (_api.ahead.value case final p?) return _still(() => _ahead = p);
    // Kept, or taken back: in one step to what this phone holds now, so nothing vanishes in between.
    final kept = await _api.kept(asNow: _view?.keptAt == null);
    if (!mounted || _api.ahead.value != null) return;
    _still(() {
      _ahead = null;
      if (kept != null && _view != null) _view = kept;
    });
  }

  /// What comes or goes above the lines they read does not push those away: the first day on the screen stays where it is.
  void _still(VoidCallback change) {
    double? y(GlobalKey? k) => switch (k?.currentContext?.findRenderObject()) {
      final RenderBox b when b.attached && b.hasSize => b.localToGlobal(Offset.zero).dy,
      _ => null,
    };
    GlobalKey? first;
    var at = double.infinity;
    if (_scroll.hasClients && _scroll.offset > 0 && !_scroll.position.isScrollingNotifier.value) {
      final bottom = MediaQuery.sizeOf(context).height;
      for (final k in _keys.values) {
        final top = y(k);
        if (top != null && top >= 0 && top < bottom && top < at) (first, at) = (k, top);
      }
    }
    setState(change);
    if (first == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final now = y(first);
      if (now == null || !_scroll.hasClients || (now - at).abs() < 1 || _scroll.position.isScrollingNotifier.value) return;
      _scroll.jumpTo((_scroll.offset + now - at).clamp(_scroll.position.minScrollExtent, _scroll.position.maxScrollExtent));
    });
  }

  Future<void> _load({bool again = true}) async {
    try {
      final v = await _api.get();
      if (!mounted) return;
      _still(() {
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
      debugPrint('[trip] not loaded: $e');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _view == null ? 'Your trip could not be loaded. Check the internet and try again.' : null;
      });
    }
  }

  // ------------------------------------------------------------------------------------- changing it

  void _mark(TripItem it, TripMark? mark) => unawaited(TripMarks.instance.set(context, it, mark));

  /// Shows that something is being kept while [work] runs.
  Future<void> _busy(Future<Object?> Function() work) async {
    setState(() => _saving = true);
    try {
      await work();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _change(TripItem item) async {
    final plan = _shown?.plan;
    if (plan != null) await _busy(() => _changes.edit(context, item, plan));
  }

  Future<void> _add(ItemKind kind, {TripItem? seed}) async {
    final plan = _shown?.plan;
    if (plan == null) return;
    final item = await Navigator.of(context).push<TripItem>(
      MaterialPageRoute(
        builder: (_) => TripItemEditor(kind: kind, seed: seed, plan: plan),
        fullscreenDialog: true,
      ),
    );
    if (item != null && mounted) await _busy(() => _changes.add(context, item));
  }

  /// A stay for the night of [day].
  Future<void> _pickBed(DateTime day, String? city) => _add(
    ItemKind.stay,
    seed: TripItem(
      id: '',
      kind: ItemKind.stay,
      place: TripSpot(name: '', city: city),
      start: wireDay(day),
      end: wireDay(DateTime(day.year, day.month, day.day + 1)),
    ),
  );

  Future<void> _addMenu({DateTime? day}) async {
    final pick = await showQuickCard<String>(context, builder: (_) => const _AddMenu());
    if (mounted && pick != null) _addPick(pick, day: day);
  }

  void _addPick(String pick, {DateTime? day}) {
    if (pick == 'import' || pick == 'plans') {
      final plan = _shown?.plan, town = pick == 'import' || day == null || plan == null ? null : townOn(plan, day);
      unawaited(context.push(pick == 'import' ? Routes.tripImport : town == null ? Routes.plans : Routes.plansOf(town.cityId, townName(town)), extra: day));
      return;
    }
    final kind = ItemKind.values.byName(pick), next = day == null ? null : DateTime(day.year, day.month, day.day + 1);
    unawaited(
      _add(
        kind,
        seed: day == null ? null : TripItem(id: '', kind: kind, start: wireDay(day), end: kind == ItemKind.stay ? wireDay(next!) : null),
      ),
    );
  }

  Future<void> _menu(TripBrief? trip, String title, TripSections s) async {
    final act = await showQuickCard<TripDo>(
      context,
      builder: (_) => TripMenu(
        title: title,
        can: {
          TripDo.add,
          TripDo.import,
          TripDo.change,
          TripDo.all,
          if (s.stage == TripStage.on || s.stage == TripStage.before) TripDo.dates,
          if (trip != null) TripDo.name,
          if (trip != null && (s.stage == TripStage.on || s.stage == TripStage.over)) TripDo.end,
        },
      ),
    );
    if (!mounted || act == null) return;
    switch (act) {
      case TripDo.add:
        await _addMenu();
      case TripDo.import:
        await context.push(Routes.tripImport);
      case TripDo.change:
        AssistantScreen.ask(context, 'Look at my trip${trip == null ? '' : ' to ${trip.title}'} and tell me what you would change');
      case TripDo.dates:
        final v = _shown;
        if (v != null) await _busy(() => shiftTrip(context, v.plan, DateTime.now(), only: {for (final i in v.itemsOf(trip)) i.id}));
      case TripDo.name:
        await _busy(() => nameTrip(context, trip!));
      case TripDo.all:
        await _trips();
      case TripDo.end:
        await _busy(() => endTrip(context, trip!));
    }
  }

  Future<void> _trips() async {
    final id = await openTrips(context);
    if (!mounted || id == null) return;
    setState(() {
      _picked = id;
      _days.clear();
      _earlier = false;
      _part = TripPart.plan;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _onSuggestion(TripSuggestion s) async {
    final a = s.action ?? const {};
    if (a['kind'] == 'rail') return showRailTicket(context, '${a['item']}');
    final item = _shown?.plan.items.where((i) => i.id == s.item).firstOrNull;
    final go = await showQuickCard<bool>(
      context,
      builder: (_) => _SuggestionCard(s: s, item: item),
    );
    if (go != true || !mounted) return;
    switch (a['kind']) {
      case 'ask':
        AssistantScreen.ask(context, '${a['text']}');
      case 'add_stay':
        await _add(
          ItemKind.stay,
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
        await _busy(
          () => _changes.apply(
            context,
            (now) => now.withItems([for (final i in now.items) i.id == item.id ? i.copyWith(place: spot) : i]),
            said: 'Swapped to ${spot.name}',
          ),
        );
      case 'edit' when item != null:
        await _change(item);
      case 'zone':
        await context.push(Routes.zone((a['zone_id'] as num).toInt()));
    }
  }

  Future<void> _open(TripItem item) async {
    final looks = _view?.forItem(item.id) ?? const <TripSuggestion>[];
    final act = await showQuickCard<String>(
      context,
      builder: (_) => TripItemSheet(item: item, suggestions: looks, rail: _view?.rail[item.id]),
    );
    if (!mounted || act == null) return;
    final now = _shown?.plan.items.where((i) => i.id == item.id).firstOrNull ?? item; // a check may have changed it
    if (act == 'edit') return _change(now);
    if (act == 'move') return _move(now);
    if (act == 'remove') return _busy(() => _changes.remove(context, now));
    if (act.startsWith('m:')) return _mark(now, TripMark.values.asNameMap()[act.substring(2)]);
    if (act.startsWith('s:')) {
      if (looks.elementAtOrNull(int.parse(act.substring(2))) case final s?) await _onSuggestion(s);
    }
  }

  // -------------------------------------------------------------------------------------- managing a day

  Future<void> _move(TripItem item) async {
    final v = _shown, now = _now();
    if (v == null) return;
    final s = sectionsOf(v.itemsOf(v.trips.where((t) => v.itemsOf(t).any((i) => i.id == item.id)).firstOrNull), now);
    await _busy(() => moveItem(context, item, v.plan, s, now));
  }

  /// Where they are, while that is known and not old.
  static LatLng? _here() => switch (LocationService.instance.lastFix.value) {
    final f? when f.age < const Duration(minutes: 20) && f.accuracyM < 3000 => LatLng(f.lat, f.lon),
    _ => null,
  };

  /// New times for the rest of today.
  Future<void> _newTimes(TripPlan plan, TripSections s) async {
    final made = await showReplan(context, plan: plan, s: s, now: _now(), here: _here());
    if (made == null || !mounted) return;
    if (made.change case final change?) {
      await _busy(() => _changes.apply(context, change, said: made.said));
    } else {
      await _arrange(plan, s.day, s, without: made.without, anew: true);
    }
  }

  /// The order of a day by hand, in the same editor as a plan of the chat.
  Future<void> _arrange(TripPlan plan, DateTime day, TripSections s, {Set<String>? without, bool anew = false}) async {
    final now = _now(), on = day == s.day && s.now?.kind == ItemKind.visit ? s.now : null, old = unticked(s, now);
    final trip = TripDay.of(
      plan,
      day,
      now,
      on: on,
      without:
          without ??
          {
            if (day == s.day && !old.ahead)
              for (final i in old.passed) i.id,
          },
      here: day == s.day ? _here() : null,
      anew: anew,
    );
    if (trip == null || trip.free == 0) return AppFeedback.show(context, 'Nothing here can be moved', kind: FeedbackKind.info);
    final got = await Navigator.of(
      context,
    ).push<DayCard>(MaterialPageRoute(builder: (_) => DayPlanEditor(card: {...trip.card, if (anew) 'new': true}), fullscreenDialog: true));
    if (got == null || !mounted) return;
    final made = daysOf(got).first, there = {for (final x in made.steps) x.key};
    final out = [
      for (final x in trip.day.steps)
        if (!there.contains(x.key)) x.name,
    ];
    await _busy(
      () => _changes.apply(
        context,
        (now) => trip.into(now, made),
        said: switch (out.length) {
          0 => 'Saved',
          1 => '${out.single} is under Any day now',
          final n => '$n places are under Any day now',
        },
      ),
    );
  }

  void _onFace(FaceDo act, NowFace f, TripSections s) {
    switch (act) {
      case FaceDo.way:
        if (f.way case final to?) wayTo(context, to);
      case FaceDo.done:
        if (f.item case final it?) _mark(it, TripMark.done);
      case FaceDo.open:
        if (f.item case final it?) unawaited(_open(it));
      case FaceDo.wake:
        if (f.item case final it?) unawaited(wakeBefore(context, it));
      case FaceDo.show:
        unawaited(context.push(Routes.flex));
      case FaceDo.ask:
        if (f.ask case final q?) AssistantScreen.ask(context, q);
      case FaceDo.bed:
        unawaited(_pickBed(s.day, _town(s)));
      case FaceDo.add:
        unawaited(_addMenu(day: s.stage == TripStage.on ? s.day : null));
    }
  }

  static String? _town(TripSections s) => (s.now ?? s.today.lastOrNull ?? s.next)?.spot?.city;

  // ------------------------------------------------------------------------------------------ build

  double _top(BuildContext context) => MediaQuery.paddingOf(context).top + AppBars.gap + AppBars.topHeight + AppSpacing.md;

  bool _isOpen(DateTime? day, TripSections s) => _days[day] ?? (day != null && day == s.openDay);

  void _toDay(DateTime day, TripSections s) {
    setState(() {
      if (day.isBefore(s.day)) _earlier = true;
      if (day != s.day) _days[day] = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final there = _keys[day]?.currentContext;
      if (there == null || !there.mounted) return;
      unawaited(
        Scrollable.ensureVisible(
          there,
          alignment: 0.16, // clear of the bar on top
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.long,
          curve: AppMotion.standard,
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: MeStore.instance.state,
    builder: (context, me, _) {
      final v = _shown, now = _now(), day = dayMeant(now);
      final own = v?.tripOn(day);
      final trip = v?.trips.where((t) => t.id == _picked).firstOrNull ?? own;
      final items = v?.itemsOf(trip) ?? const <TripItem>[];
      // What Saarthi knows of them is about the trip they are on.
      final s = v == null ? null : sectionsOf(items, now, me: trip?.id == own?.id ? me : null);
      final title = trip?.title ?? v?.plan.title ?? 'Your trip';
      return Scaffold(
        backgroundColor: AppColors.background,
        body: Stack(
          children: [
            Positioned.fill(
              child: v == null
                  ? (_loading
                        ? _Loading(top: _top(context))
                        : Center(
                            child: _Message(icon: Iconsax.cloud_cross, text: _error ?? 'Nothing here yet', onRetry: _load),
                          ))
                  : RefreshIndicator(
                      edgeOffset: _top(context),
                      onRefresh: () => _load(again: false),
                      child: v.plan.isEmpty ? _Empty(onPick: _addPick, onTrips: _trips, top: _top(context)) : _body(v, trip, own, items, s!, now, me),
                    ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SaarthiTopBar(
                title: title,
                icon: Iconsax.routing_2,
                compactStatus: true,
                actions: [
                  if (_saving)
                    const Padding(
                      padding: EdgeInsets.all(14),
                      child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                    ),
                  TourSpot(
                    Spots.tickets,
                    ready: v != null && !v.plan.isEmpty,
                    child: IconButton(
                      tooltip: 'Import tickets and plans',
                      onPressed: () => context.push(Routes.tripImport),
                      icon: const Icon(Iconsax.document_upload),
                    ),
                  ),
                  if (s != null && !v!.plan.isEmpty)
                    IconButton(tooltip: 'More for this trip', onPressed: () => _menu(trip, title, s), icon: const Icon(Icons.more_vert_rounded)),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );

  Widget _body(TripView v, TripBrief? trip, TripBrief? own, List<TripItem> items, TripSections s, DateTime now, MeState? me) {
    final ids = {for (final i in items) i.id};
    // What is about something of today stands on its own line there.
    final past = {
      for (final (_, its) in s.earlier)
        for (final i in its) i.id,
      if (s.stage == TripStage.on)
        for (final i in [...s.today, ?s.tonight]) i.id,
    };
    final warn = [
      for (final x in v.suggestions)
        if (x.warn && !past.contains(x.item) && (ids.contains(x.item) || !v.plan.items.any((i) => i.id == x.item))) x,
    ];
    final face = faceOf(s, now, me: me, woken: (leg) => wakes(leg) != null), known = s.seen ? me : null;
    final around = switch (s.stage) {
      TripStage.on => s.now?.spot ?? s.today.where((i) => !s.behind.contains(i.id)).firstOrNull?.spot ?? s.tonight?.place ?? s.today.lastOrNull?.spot,
      TripStage.over => null,
      _ =>
        [for (final (_, its) in s.coming) ...its, ...s.anyDay].where((i) => i.kind != ItemKind.travel).firstOrNull?.place ??
            s.coming.firstOrNull?.$2.firstOrNull?.to,
    };
    final others = [
      for (final t in v.trips)
        if (t.id != trip?.id && (t.from?.isAfter(s.day) ?? true)) t,
    ];

    bool movable(TripItem i) => i.mark == null && !keepsTime(i) && (i.place?.placed ?? false);
    VoidCallback? arrange(DateTime? day, List<TripItem> its) =>
        day == null || day.isBefore(s.day) || its.where(movable).length < (its.length > 1 ? 1 : 2) ? null : () => unawaited(_arrange(v.plan, day, s));
    VoidCallback? plan(DateTime? day, List<TripItem> its) {
      if (day == null || day.isBefore(s.day) || its.where((i) => i.isSight).length > 1) return null;
      final town = townOn(v.plan.withItems(items), day);
      return town == null ? null : () => unawaited(openPlanDay(context, day, town));
    }

    Widget rows(List<TripItem> its, DateTime? day) => DayRows(
      items: its,
      onHold: arrange(day, its),
      day: day,
      now: now,
      onOpen: _open,
      onMark: _mark,
      looks: v.forItem,
      onLook: _onSuggestion,
      on: s.now,
    );
    (TripItem, String)? away(DateTime? day, List<TripItem> its) {
      final leg = day == null || day.isBefore(s.day) ? null : awayInto(v.plan.withItems(items), day);
      return leg == null || its.any((i) => i.id == leg.id) ? null : (leg, untilWords(leg, day!));
    }

    Widget tile(DateTime? day, List<TripItem> its) => Padding(
      key: _keys[day] ??= GlobalKey(),
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: DayTile(
        day: day,
        today: s.day,
        items: its,
        open: _isOpen(day, s),
        onTap: () => setState(() => _days[day] = !_isOpen(day, s)),
        onAdd: day != null && day.isBefore(s.day) ? null : () => unawaited(_addMenu(day: day)),
        town: day == null ? null : townsWords(townsOn(v.plan.withItems(items), day)),
        away: away(day, its),
        onAway: () => _open(away(day, its)!.$1),
        tools: [
          if (arrange(day, its) case final go?) AddLine(icon: Iconsax.arrow_3, label: 'Arrange', onTap: go),
          if (plan(day, its) case final go?) AddLine(icon: Iconsax.magic_star, label: 'Let Saarthi plan it', onTap: go),
          if (day != null && !day.isBefore(s.day) && its.any((i) => i.isSight && i.mark == null))
            AddLine(icon: Iconsax.camera, label: 'Photo ideas', onTap: () => unawaited(showDayIdeas(context, day, its))),
        ],
        child: rows(its, day),
      ),
    );

    return SingleChildScrollView(
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(AppSpacing.lg, _top(context), AppSpacing.lg, AppBars.bottomSpace(MediaQuery.paddingOf(context)) + AppSpacing.md),
      child: EntranceScope(
        key: ValueKey((trip?.id, _part)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (v.keptAt != null && _error != null) PointLine(icon: Iconsax.cloud_cross, text: 'Offline: as it was ${whenText(wireTime(v.keptAt!))}'),
            if (trip?.id != own?.id)
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                  child: ActionChip(
                    avatar: Icon(Icons.arrow_back_rounded, size: 16, color: AppColors.primary),
                    label: Text(own!.title),
                    tooltip: 'Back to this trip',
                    onPressed: () => setState(() => _picked = null),
                  ),
                ),
              ),
            if (trip != null) ...[_parts(v, trip, items, s, now), const SizedBox(height: AppSpacing.md)],
            if (trip != null && _part != TripPart.plan)
              _other(v, trip, items, s, now)
            else ...[
              Entrance(
                child: TripHead(s: s, onDay: (d) => _toDay(d, s)),
              ),
              SizedBox(height: s.first == null ? 0 : AppSpacing.md),
              TourSpot(
                Spots.today,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Entrance(
                      order: 1,
                      child: NowCard(
                        face: face,
                        onDo: (act) => _onFace(act, face, s),
                        onOpen: face.item == null ? null : () => unawaited(_open(face.item!)),
                        sure: known?.sure,
                        onHow: () => unawaited(showHow(context, plan: v.plan)),
                        planOnly: s.stage == TripStage.on && MeStore.instance.on && known == null,
                      ),
                    ),
                    // What Saarthi asks is about now.
                    if (trip?.id == own?.id) const OpenQuestion(padding: EdgeInsets.only(top: AppSpacing.md)),
                    ..._look(warn),
                    if (s.stage == TripStage.on)
                      Entrance(
                        key: _keys[s.day] ??= GlobalKey(),
                        order: 2,
                        child: TodayList(
                          s: s,
                          now: now,
                          roads: _tab.value,
                          onOpen: _open,
                          onMark: _mark,
                          looks: v.forItem,
                          onLook: _onSuggestion,
                          onAdd: () => unawaited(_addMenu(day: s.day)),
                          onPick: () => unawaited(_pickBed(s.day, _town(s))),
                          behind: behindBy(s, now),
                          onNew: now.hour >= 4 && now.hour < 22 && s.today.any((i) => movable(i) && i.id != s.now?.id)
                              ? () => unawaited(_newTimes(v.plan, s))
                              : null,
                          onArrange: now.hour < 4 || now.hour >= 22 ? null : arrange(s.day, s.today),
                          onPlan: now.hour < 4 || now.hour >= 19 ? null : plan(s.day, s.today),
                        ),
                      ),
                  ],
                ),
              ),
              TripAround(spot: around, items: items, now: now, title: s.stage == TripStage.on ? null : _worth(around)),
              if (around != null && (around.city != null || around.cityId != null))
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.md),
                  child: PlansDoor(cityId: around.cityId, city: around.city, top: AppSpacing.sm),
                ),
              if (s.ahead.isNotEmpty) ...[
                PartTitle(s.stage == TripStage.on ? 'Coming up' : 'Day by day'),
                for (final (d, its) in s.ahead) tile(d, its),
              ],
              if (s.anyDay.isNotEmpty) ...[const PartTitle('Any day'), tile(null, s.anyDay)],
              if (s.stage == TripStage.over) ...[
                const PartTitle('Day by day'),
                if (s.today.isNotEmpty) tile(s.day, s.today),
                for (final (d, its) in s.earlier) tile(d, its),
              ] else if (s.earlier.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.lg),
                _Earlier(days: s.earlier, today: s.day, open: _earlier, onTap: () => setState(() => _earlier = !_earlier)),
                const SizedBox(height: AppSpacing.sm),
                if (_earlier)
                  for (final (d, its) in s.earlier) tile(d, its),
              ],
              if (others.isNotEmpty) ...[const SizedBox(height: AppSpacing.sm), _OtherTrips(next: others.first, day: s.day, onTap: _trips)],
            ],
          ],
        ),
      ),
    );
  }

  Widget _parts(TripView v, TripBrief trip, List<TripItem> items, TripSections s, DateTime now) => ValueListenableBuilder(
    valueListenable: TripMoney.instance.purses,
    builder: (_, all, _) => TripPartsRow(
      parts: [
        for (final p in TripPart.values)
          if (p != TripPart.money || TripMoney.instance.served) p,
      ],
      at: _part,
      look: {
        if (items.any((i) => i.status == 'waitlist' && !isOver(i, now) && (v.rail[i.id]?.chartMade(now) ?? false))) TripPart.tickets,
        if (s.stage == TripStage.over && (all[trip.id]?.settle.isNotEmpty ?? false)) TripPart.money,
      },
      onPick: (p) => setState(() => _part = p),
    ),
  );

  /// The parts beside the plan.
  Widget _other(TripView v, TripBrief trip, List<TripItem> items, TripSections s, DateTime now) => switch (_part) {
    TripPart.tickets => TicketsPart(items: items, rail: v.rail, now: now, onOpen: _open, onImport: () => unawaited(context.push(Routes.tripImport))),
    TripPart.money => MoneyPart(trip: trip.id, title: trip.title, items: items, today: s.day, last: s.stage == TripStage.on ? s.last : null),
    _ => MemoriesPart(
      days: [if (s.today.isNotEmpty) (s.day, s.today), ...s.earlier],
      today: s.day,
      now: now,
      onOpen: _open,
      onTrips: () => unawaited(_trips()),
      trip: trip.id,
      name: trip.named ? trip.title : null,
    ),
  };

  static String? _worth(TripSpot? spot) => spot == null ? null : 'Worth seeing in ${spot.city ?? spot.name}';

  /// What needs a look, two rows at most and the rest on a card.
  List<Widget> _look(List<TripSuggestion> warn) => [
    if (warn.isNotEmpty) ...[
      PartTitle('Needs a look', note: '${warn.length}'),
      TripCard(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.xs),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final x in warn.take(2)) SuggestionRow(s: x, onTap: () => _onSuggestion(x)),
            if (warn.length > 2)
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
        ),
      ),
    ],
  ];
}

/// The days behind, closed: "Yesterday  5 done, 1 skipped".
class _Earlier extends StatelessWidget {
  const _Earlier({required this.days, required this.today, required this.open, required this.onTap});

  final List<(DateTime, List<TripItem>)> days;
  final DateTime today;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final one = days.length == 1 ? days.single.$1 : null;
    return _Line(
      icon: Iconsax.clock,
      title: one == null ? 'Earlier' : (daysBetween(one, today) == 1 ? 'Yesterday' : dayText(one)),
      line: [
        if (one == null) '${days.length} days',
        doneWords([for (final (_, its) in days) ...its]),
      ].join('  ·  '),
      open: open,
      onTap: onTap,
    );
  }
}

class _OtherTrips extends StatelessWidget {
  const _OtherTrips({required this.next, required this.day, required this.onTap});

  final TripBrief next;
  final DateTime day;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => _Line(
    icon: Iconsax.calendar_1,
    title: 'Next trip: ${next.title}',
    line: next.from == null ? 'No dates yet' : '${dayText(next.from!)}, in ${daysBetween(day, next.from!)} days',
    onTap: onTap,
  );
}

/// One quiet line that leads somewhere, or opens what is under it.
class _Line extends StatelessWidget {
  const _Line({required this.icon, required this.title, required this.line, required this.onTap, this.open});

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
        onTap: onTap,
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
                    Text(
                      line,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, height: 1.4, color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),
              AnimatedRotation(
                turns: open ?? false ? 0.5 : 0,
                duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.medium,
                child: Icon(
                  open == null ? Iconsax.arrow_right_3 : Iconsax.arrow_down_1,
                  size: open == null ? 16 : 18,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// What a suggestion is about, and what a tap would do.
class _SuggestionCard extends StatelessWidget {
  const _SuggestionCard({required this.s, this.item});

  final TripSuggestion s;
  final TripItem? item;

  @override
  Widget build(BuildContext context) {
    final a = s.action ?? const {};
    final label = switch (a['kind']) {
      'add_stay' => 'Add a stay',
      'swap' => 'Swap to ${a['name']}',
      'edit' => 'Change it',
      'zone' => 'See the area',
      'ask' => 'Sort it out with Saarthi',
      _ => null,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            IconDisc(cardIcon(s.icon), color: s.warn ? AppColors.warningText : AppColors.primary, size: 42),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Text(s.title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            ),
          ],
        ),
        if (s.line.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.md),
          Text(s.line, style: TextStyle(fontSize: 14, height: 1.4, color: AppColors.textSecondary)),
        ],
        if (item case final it?) ...[const SizedBox(height: AppSpacing.md), PointLine(icon: it.icon, text: it.label)],
        if (label != null) ...[
          const SizedBox(height: AppSpacing.lg),
          SizedBox(
            width: double.infinity,
            child: FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(label)),
          ),
        ],
      ],
    );
  }
}

/// The page's own shape while it is read for the first time.
class _Loading extends StatelessWidget {
  const _Loading({required this.top});

  final double top;

  @override
  Widget build(BuildContext context) {
    final day = DateTime(2026, 5, 4);
    TripItem it(String name, String at) => TripItem(
      id: name,
      kind: ItemKind.visit,
      place: TripSpot(name: name),
      start: '2026-05-04T$at',
    );
    final items = [it('The old palace', '10:00'), it('A garden by the lake', '13:00'), it('The evening market', '18:00')];
    return LoadingSkeleton(
      child: ListView(
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(AppSpacing.lg, top, AppSpacing.lg, 0),
        children: [
          NowCard(
            face: NowFace(Iconsax.location, 'NEXT', items.first.label, line: '10:00 am'),
            onDo: (_) {},
          ),
          const PartTitle('Today'),
          TripCard(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: DayRows(items: items, day: day, now: day, onOpen: (_) {}),
          ),
        ],
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.onPick, required this.onTrips, this.top = 0});

  final ValueChanged<String> onPick;
  final VoidCallback onTrips;
  final double top;

  @override
  Widget build(BuildContext context) => ListView(
    padding: EdgeInsets.fromLTRB(
      AppSpacing.lg,
      AppSpacing.lg + top,
      AppSpacing.lg,
      AppBars.bottomSpace(MediaQuery.paddingOf(context)) + AppSpacing.md,
    ),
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
      const SizedBox(height: AppSpacing.lg),
      _Line(icon: Iconsax.flag, title: 'Earlier trips', line: 'Day by day, as they were', onTap: onTrips),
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
                      Text(
                        title,
                        style: TextStyle(fontSize: big ? 16 : 15, fontWeight: FontWeight.w700),
                      ),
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
        tile('import', Iconsax.document_upload, 'Import tickets and plans', 'PDF, screenshots, photos, a message or your voice', big: true),
        const SizedBox(height: AppSpacing.sm),
        tile('plans', Iconsax.magic_star, 'A ready day', 'Whole days in a town, with times and the way'),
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
        Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.textSecondary),
        ),
        const SizedBox(height: AppSpacing.md),
        FilledButton.tonal(onPressed: onRetry, child: const Text('Try again')),
      ],
    ),
  );
}
