// lib/features/plans/day_plan_card.dart
//
// A day as Saarthi planned it, under the answer: the way through it on a small map, its places with their times and the way
// between them, and one tap that puts it into the trip. Whether it is in the trip is read from the trip itself, so the card
// is right however it got there or left it.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../core/places/free_picture.dart';
import '../../core/ui/fold.dart';
import '../../core/ui/motion.dart';
import '../../core/ui/place_picture.dart';
import '../../utils/app_colors.dart';
import '../ai/assistant/build_in.dart';
import '../ai/assistant/chat_cards.dart' show CardChanged, cardIcon;
import '../guide/city_pack.dart';
import '../guide/guide_sheets.dart';
import '../map/shown_route.dart';
import '../map/stop_pins.dart';
import '../map/trip_roads.dart';
import '../map/way_on_map.dart';
import '../near/near_row.dart' show NearCredit;
import '../trips/trip_api.dart';
import '../trips/trip_changes.dart';
import '../trips/trip_plan.dart';
import '../trips/trip_preview_screen.dart';
import '../../widgets/app_feedback.dart';
import 'day_map.dart';
import 'day_plan.dart';
import 'day_plan_editor.dart';

class DayPlanCard extends StatefulWidget {
  const DayPlanCard({super.key, required this.card, required this.onChanged, this.since});

  final DayCard card;
  final CardChanged onChanged;

  /// When it came, if that was just now: then it builds itself.
  final DateTime? since;

  @override
  State<DayPlanCard> createState() => _DayPlanCardState();
}

class _DayPlanCardState extends State<DayPlanCard> {
  /// A day opens as its first steps; the rest unfold on a tap.
  static const _peek = 4;

  late DayCard _card = widget.card;
  int _at = 0;
  bool _all = false;
  bool _busy = false;
  InTrip _in = InTrip.no;

  /// Today's plan moves on when its next step begins or ends.
  Timer? _turn;

  @override
  void initState() {
    super.initState();
    TripApi.instance.changed.addListener(_look);
    unawaited(_look());
    _watch();
  }

  @override
  void didUpdateWidget(DayPlanCard old) {
    super.didUpdateWidget(old);
    if (identical(old.card, widget.card)) return;
    _card = widget.card;
    unawaited(_look());
    _watch();
  }

  @override
  void dispose() {
    _turn?.cancel();
    TripApi.instance.changed.removeListener(_look);
    super.dispose();
  }

  void _watch() {
    _turn?.cancel();
    final now = DateTime.now(), next = [for (final d in daysOf(_card)) ?nextTurn(d, now)].firstOrNull;
    if (next == null) return;
    _turn = Timer(next + const Duration(seconds: 1), () {
      setState(() {});
      _watch();
    });
  }

  Future<void> _look() async {
    final trip = (await TripApi.instance.kept())?.plan;
    if (mounted) setState(() => _in = inTrip(trip, _card));
  }

  void _keep(DayCard card, String summary) {
    setState(() => _card = card);
    widget.onChanged(card, summary: summary);
    unawaited(_look());
    _watch();
  }

  Future<void> _edit() async {
    HapticFeedback.selectionClick();
    final changed = await Navigator.of(context).push<DayCard>(
      MaterialPageRoute(
        builder: (_) => DayPlanEditor(card: _card, at: _at),
        fullscreenDialog: true,
      ),
    );
    if (changed != null && mounted) _keep(changed, changeWords(changed, daysOf(changed)[_at]));
  }

  /// Older cards hold a day without its date: then they say which one it is.
  Future<DayCard?> _dated() async {
    if (daysOf(_card).every((d) => d.date != null)) return _card;
    final now = DateTime.now(), today = DateTime(now.year, now.month, now.day);
    final day = await showDatePicker(
      context: context,
      helpText: 'Which day is it for?',
      initialDate: today.add(const Duration(days: 1)),
      firstDate: today,
      lastDate: DateTime(now.year + 2, 12, 31),
    );
    return day == null ? null : {..._card, 'date': wireDay(day)};
  }

  Future<void> _add() async {
    final card = await _dated();
    if (card == null || !mounted) return;
    HapticFeedback.lightImpact();
    setState(() => _busy = true);
    final days = [for (final d in daysOf(card)) ?d.date];
    try {
      final trip = (await TripApi.instance.kept() ?? await TripApi.instance.get()).plan;
      if (!mounted) return;
      final bool done;
      if (touched(trip, card).isEmpty) {
        done = await TripChanges.instance.apply(
          context,
          (now) => intoTrip(now, card),
          said: days.length == 1 ? 'In your trip: ${dayText(days.single)}' : 'In your trip: ${days.length} days',
        );
      } else {
        // Something of their own makes way or lies at the same time: they look at it first.
        final preview = await TripApi.instance.preview(intoTrip(trip, card));
        if (!mounted) return;
        final out = await Navigator.of(context).push<PreviewOutcome>(
          MaterialPageRoute(
            builder: (_) => TripPreviewScreen(preview: preview, title: 'Into your trip', from: '${card['title'] ?? 'Day plan'}'),
          ),
        );
        done = out is PreviewKept;
      }
      if (done && mounted) {
        _keep({...card, 'added': signature(card)}, 'Put the day plan "${card['title'] ?? 'Day plan'}" into their trip.');
      }
    } catch (e) {
      debugPrint('[plan] not added: $e');
      if (mounted) AppFeedback.show(context, 'Could not save. Check the internet and try again.', kind: FeedbackKind.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The places in their order on the big map, with the roads between them.
  void _onMap(PlannedDay day) {
    final stops = <RouteStop>[
      for (final s in day.steps)
        if (s.at case final at?)
          RouteStop(at, s.name, googleId: s.photos.googleId, picture: s.picture),
    ];
    if (stops.isEmpty) return;
    HapticFeedback.selectionClick();
    if (stops.length == 1) {
      final s = stops.single;
      return WayOnMap.show(context, s.name, lat: s.at.latitude, lng: s.at.longitude);
    }
    final way = ShownRoute.day('${_card['title'] ?? 'The day'}', stops);
    WayOnMap.route(context, way);
    unawaited(
      TripRoads.instance.legs([for (var i = 0; i + 1 < stops.length; i++) (a: stops[i].at, b: stops[i + 1].at)]).then((legs) {
        if (identical(ShownRoute.current.value, way)) ShownRoute.current.value = way.onRoads(legs);
      }),
    );
  }

  /// What the guide on the phone says about the place, else where it is.
  Future<void> _open(DayStep s) async {
    HapticFeedback.selectionClick();
    final eat = s.eat;
    final days = daysOf(_card), id = (eat ?? s.raw)['place_id'];
    final town = townOfDay(_card, days[math.min(_at, days.length - 1)]);
    if (id is num && town.id != null) {
      final pack = await CityPacks.instance.load(town.id!);
      final place = pack?.places.where((p) => p.id == id).firstOrNull;
      if (!mounted) return;
      if (pack != null && place != null) return showPlaceSheet(context, pack: pack, place: place);
    }
    final (lat, lng) = ((eat ?? s.raw)['lat'], (eat ?? s.raw)['lng']);
    if (lat is! num || lng is! num) return;
    WayOnMap.show(
      context,
      '${(eat ?? s.raw)['name']}',
      lat: lat.toDouble(),
      lng: lng.toDouble(),
      googleId: s.raw['gplace'] as String?,
      city: town.name,
    );
  }

  void _unfold() {
    HapticFeedback.selectionClick();
    if (_all) foldIntoView(context);
    setState(() => _all = !_all);
  }

  @override
  Widget build(BuildContext context) {
    final days = daysOf(_card), day = days[math.min(_at, days.length - 1)];
    final numbered = day.numbered;
    final now = DateTime.now(), done = progressOf(day, now);
    bool past(PlannedDay d) => d.date != null && daysBetween(now, d.date!) < 0;
    final over = days.every(past);
    final longer = numbered.length > _peek + 1;
    // Closed, today's plan opens at the step they are at.
    final first = _all || !longer ? 0 : math.min(done.over, numbered.length - _peek);
    final shown = _all || !longer ? numbered : numbered.skip(first).take(_peek).toList();
    final fresh = widget.since != null && now.difference(widget.since!) < const Duration(seconds: 2);
    final inside = _in == InTrip.yes;
    var place = 2;
    Widget part(Widget child) => BuildIn(since: widget.since, place: place++, child: child);
    return AnimatedContainer(
      duration: AppMotion.medium,
      width: double.infinity,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadii.lgAll,
        border: Border.all(color: inside ? AppColors.successText.withValues(alpha: 0.5) : AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Stack(
            children: [
              DayMap(
                day: day,
                fresh: fresh,
                done: done,
                signs: [
                  if (day.weather != null) (Alignment.topRight, const Size(136, 28)),
                  (Alignment.bottomRight, const Size(30, 26)),
                ],
              ),
              Positioned.fill(
                child: Material(
                  type: MaterialType.transparency,
                  child: Semantics(
                    button: true,
                    label: 'Show the day on the map',
                    child: InkWell(onTap: () => _onMap(day), child: const SizedBox.expand()),
                  ),
                ),
              ),
              if (day.weather case final w?) Positioned(top: DayMap.inset, right: DayMap.inset, child: _Weather(w)),
              Positioned(
                right: DayMap.inset,
                bottom: DayMap.inset,
                child: IgnorePointer(
                  child: _Pill(child: Icon(Iconsax.maximize_4, size: 14, color: AppColors.textPrimary)),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.md, AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _Header(
                  title: '${_card['title'] ?? 'Day plan'}',
                  subtitle: [
                    if (day.date case final d?) dayWords(d, now),
                    if (day.raw['town'] case final String town) town,
                    day.places == 1 ? '1 place' : '${day.places} places',
                  ].join('  ·  '),
                  onEdit: past(day) || done.over == numbered.length || _card['editable'] != true ? null : _edit,
                ),
                if (days.length > 1)
                  _Days(
                    days: days,
                    chosen: _at,
                    onChoose: (i) {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _at = i;
                        _all = false;
                      });
                    },
                  ),
                _Numbers(day),
                AnimatedSize(
                  duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.medium,
                  curve: AppMotion.standard,
                  alignment: Alignment.topCenter,
                  child: SwapFade(
                    child: Column(
                      key: ValueKey(_at),
                      children: [
                        for (final (i, (n, s)) in shown.indexed)
                          part(
                            StepRow(
                              step: s,
                              number: n,
                              next: first + i + 1 < numbered.length ? numbered[first + i + 1].$2 : null,
                              last: i + 1 == shown.length,
                              over: first + i < done.over,
                              here: first + i >= done.over && first + i < done.begun,
                              onTap: () => _open(s),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (longer) _More(open: _all, text: _all ? 'Show less' : 'Show all ${numbered.length} steps', onTap: _unfold),
                for (final t in day.tips.take(_all ? 6 : 2))
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.sm),
                    child: _Line(cardIcon(t['icon']), '${t['text']}'),
                  ),
                if (_card['credit'] case final String credit) ...[const SizedBox(height: AppSpacing.sm), NearCredit(credit)],
                if (shown.any((s) => s.$2.picture != null)) ...[
                  SizedBox(height: _card['credit'] is String ? AppSpacing.xxs : AppSpacing.sm),
                  const NearCredit(FreePicture.source),
                ],
                if (!over || inside) ...[const SizedBox(height: AppSpacing.md), _action(days, inside: inside)],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _action(List<PlannedDay> days, {required bool inside}) {
    final all = days.length;
    final (icon, label) = switch (_in) {
      InTrip.older => (Iconsax.refresh, 'Update my trip'),
      InTrip.other => (Iconsax.refresh, 'Use this plan instead'),
      _ => (
        Iconsax.calendar_add,
        all == 1 ? 'Add to my trip' : (all == 2 ? 'Add both days to my trip' : 'Add all $all days to my trip'),
      ),
    };
    return SwapFade(
      alignment: Alignment.center,
      child: inside
          ? SizedBox(
              key: const ValueKey('in'),
              height: 48,
              child: Row(
                children: [
                  _Tick(color: AppColors.successText),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      'In your trip',
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                    ),
                  ),
                  TextButton(onPressed: () => context.go(Routes.trip), child: const Text('Open trip')),
                ],
              ),
            )
          : SizedBox(
              key: const ValueKey('add'),
              width: double.infinity,
              height: 48,
              child: FilledButton.icon(
                onPressed: _busy ? () {} : _add,
                icon: _busy
                    ? SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.onPrimary))
                    : Icon(icon, size: 18),
                label: Text(_busy ? 'Adding to your trip' : label),
              ),
            ),
    );
  }
}

/// "Tomorrow, 25 December", "Friday 25 December".
String dayWords(DateTime day, DateTime now) => switch (daysBetween(now, day)) {
  0 => 'Today, ${DateFormat('d MMMM').format(day)}',
  1 => 'Tomorrow, ${DateFormat('d MMMM').format(day)}',
  _ => DateFormat('EEEE d MMMM').format(day),
};

class _Header extends StatelessWidget {
  const _Header({required this.title, required this.subtitle, required this.onEdit});

  final String title;
  final String subtitle;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 16.5, height: 1.25, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
            ),
            const SizedBox(height: 1),
            Text(subtitle, style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
          ],
        ),
      ),
      if (onEdit != null)
        // Its word ends where the card's text ends.
        Transform.translate(
          offset: const Offset(10, 0),
          child: TextButton.icon(
            style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10)),
            onPressed: onEdit,
            icon: const Icon(Iconsax.edit_2, size: 16),
            label: const Text('Edit'),
          ),
        ),
    ],
  );
}

class _Days extends StatelessWidget {
  const _Days({required this.days, required this.chosen, required this.onChoose});

  final List<PlannedDay> days;
  final int chosen;
  final ValueChanged<int> onChoose;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.sm),
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final (i, d) in days.indexed)
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.sm),
              child: ChoiceChip(
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
                label: Text(d.date == null ? 'Day ${i + 1}' : dayText(d.date!)),
                selected: i == chosen,
                onSelected: (_) => onChoose(i),
              ),
            ),
        ],
      ),
    ),
  );
}

/// How far, how long on the way and what the tickets cost, as small tiles.
class _Numbers extends StatelessWidget {
  const _Numbers(this.day);

  final PlannedDay day;

  @override
  Widget build(BuildContext context) {
    final km = day.km, cost = day.tickets;
    final tiles = [
      if (km > 0) (Iconsax.routing, '${km.toStringAsFixed(km < 10 ? 1 : 0)} km', 'in all'),
      if (day.travel > 0) (Iconsax.clock, lengthOf(day.travel), 'on the way'),
      // Only what is known is added up: with places of unknown price it is no total.
      if (cost > 0) (Iconsax.ticket, '${day.allPriced ? '' : 'from '}₹${NumberFormat.decimalPattern('en_IN').format(cost)}', 'tickets'),
    ];
    if (tiles.isEmpty) return const SizedBox(height: AppSpacing.md);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
      child: Row(
        children: [
          for (final (i, (icon, value, label)) in tiles.indexed) ...[
            if (i > 0) const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm + 2, vertical: AppSpacing.sm),
                decoration: BoxDecoration(color: AppColors.surfaceVariant, borderRadius: AppRadii.mdAll),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(icon, size: 13, color: AppColors.primary),
                        const SizedBox(width: AppSpacing.xs),
                        Expanded(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 1),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        value,
                        style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// One step of the day with the way to the next: its picture or the sign of its kind, the number it has on the map, when,
/// and what to know.
class StepRow extends StatelessWidget {
  const StepRow({
    super.key,
    required this.step,
    required this.number,
    required this.next,
    required this.last,
    required this.onTap,
    this.over = false,
    this.here = false,
  });

  final DayStep step;
  final int? number;

  /// The step after it.
  final DayStep? next;

  /// Nothing is drawn below it.
  final bool last;

  /// Behind them today, or where they are now.
  final bool over, here;
  final VoidCallback onTap;

  static final _clock = RegExp(r'\b([01]?\d|2[0-3]):([0-5]\d)\b');

  @override
  Widget build(BuildContext context) {
    final s = step, on = next, eat = s.eat;
    final opens = s.at != null || eat != null;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Column(
            children: [
              StepTile(step: s, number: number, over: over, opens: true),
              if (!last)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: CustomPaint(
                      size: const Size(3, double.infinity),
                      painter: _Rail(
                        color: AppColors.primary.withValues(alpha: !over && on != null && on.travel > 0 ? 0.55 : 0.25),
                        dotted: on == null || on.onFoot || on.travel == 0,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                InkWell(
                  borderRadius: AppRadii.smAll,
                  onTap: opens ? onTap : null,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: StepTile.size),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                s.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14.5,
                                  height: 1.25,
                                  fontWeight: FontWeight.w700,
                                  color: over ? AppColors.textSecondary : AppColors.textPrimary,
                                ),
                              ),
                            ),
                            if (here || s.fixed)
                              Padding(
                                padding: const EdgeInsets.only(left: AppSpacing.sm),
                                child: StepSign(here ? 'Now' : 'In your trip', strong: here),
                              ),
                          ],
                        ),
                        Text(
                          s.leaves ? 'Be there by ${clockOf(s.start)}' : spanOf(s.start, s.end),
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.4,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        if (eat != null)
                          _Fact(Icons.restaurant_outlined, '${eat['name']}', color: AppColors.primary, strong: true)
                        else if ((s.isMeal || s.leaves) && s.note != null)
                          _Fact(
                            s.isMeal ? Iconsax.location : Iconsax.ticket,
                            s.note!.replaceAllMapped(_clock, (m) => clockOf(int.parse(m[1]!) * 60 + int.parse(m[2]!))),
                          ),
                        if (s.isNew && (s.ticket != null || s.closing != null))
                          Wrap(
                            spacing: AppSpacing.md,
                            children: [
                              if (s.ticket case final t?) _Fact(Iconsax.ticket, t == 'Free' ? 'Free entry' : t),
                              if (s.closing case final t?) _Fact(Iconsax.clock, 'Closes ${clockOf(t)}'),
                            ],
                          ),
                        if (s.why case final w? when s.isNew) _Fact(Iconsax.heart, w),
                        if (s.warn case final w?) _Fact(Iconsax.warning_2, w, color: AppColors.warningText, strong: true),
                      ],
                    ),
                  ),
                ),
                if (!last) _WayOn(on),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The sign of a step's kind.
class StepSignBand extends StatelessWidget {
  const StepSignBand(this.step, {super.key});

  final DayStep step;

  @override
  Widget build(BuildContext context) => CategoryBand(
    step.isMeal ? 'food' : step.category ?? '',
    icon: step.isMeal ? Icons.restaurant_outlined : (step.category == null ? cardIcon(step.raw['icon']) : null),
    size: 22,
  );
}

/// The picture of a step, or the sign of its kind, with the number it has on the map.
class StepTile extends StatelessWidget {
  const StepTile({super.key, required this.step, required this.number, this.over = false, this.opens = false});

  static const size = 46.0;

  final DayStep step;
  final int? number;

  /// Behind them: pale, as on the map.
  final bool over;

  /// A tap shows its picture large.
  final bool opens;

  @override
  Widget build(BuildContext context) {
    final s = step;
    return AnimatedOpacity(
      opacity: over ? 0.45 : 1,
      duration: AppMotion.medium,
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            SightThumb(
              s.picture,
              size: size,
              large: opens ? s.photos : null,
              sign: ClipRRect(borderRadius: AppRadii.mdAll, child: StepSignBand(s)),
            ),
            if (number case final n?)
              Positioned(
                right: -6,
                bottom: -6,
                child: DecoratedBox(
                  decoration: BoxDecoration(color: AppColors.surface, shape: BoxShape.circle),
                  child: Padding(padding: const EdgeInsets.all(2), child: StopPinIcon.head(n, size: 21)),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The way to the next step and the time left before it.
class _WayOn extends StatelessWidget {
  const _WayOn(this.next);

  final DayStep? next;

  @override
  Widget build(BuildContext context) {
    final on = next;
    final style = TextStyle(fontSize: 12, color: AppColors.textSecondary);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 16),
        child: on == null || (on.travel == 0 && on.wait == 0)
            ? null
            : Row(
                children: [
                  if (on.travel > 0) ...[
                    Icon(on.onFoot ? Icons.directions_walk : Icons.local_taxi_outlined, size: 14, color: AppColors.textSecondary),
                    const SizedBox(width: AppSpacing.xs),
                    Text('${lengthOf(on.travel)} ${on.onFoot ? 'walk' : 'by road'}', style: style),
                  ],
                  if (on.travel > 0 && on.wait > 0) const SizedBox(width: AppSpacing.md),
                  if (on.wait > 0) ...[
                    Icon(Iconsax.coffee, size: 14, color: AppColors.textSecondary),
                    const SizedBox(width: AppSpacing.xs),
                    Flexible(
                      child: Text('${lengthOf(on.wait)} free', maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
                    ),
                  ],
                ],
              ),
      ),
    );
  }
}

class _Rail extends CustomPainter {
  const _Rail({required this.color, required this.dotted});

  final Color color;
  final bool dotted;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    final x = size.width / 2;
    if (!dotted) {
      canvas.drawLine(Offset(x, 1), Offset(x, size.height - 1), paint);
      return;
    }
    final n = math.max(1, (size.height / 6).floor());
    for (var i = 0; i < n; i++) {
      canvas.drawCircle(Offset(x, (i + 0.5) * size.height / n), 1.4, paint);
    }
  }

  @override
  bool shouldRepaint(_Rail old) => old.color != color || old.dotted != dotted;
}

class _Fact extends StatelessWidget {
  const _Fact(this.icon, this.text, {this.color, this.strong = false});

  final IconData icon;
  final String text;
  final Color? color;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final c = color ?? AppColors.textSecondary;
    return Padding(
      padding: const EdgeInsets.only(top: 1),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: c),
          const SizedBox(width: AppSpacing.xs),
          Flexible(
            child: Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12.5, height: 1.35, fontWeight: strong ? FontWeight.w600 : FontWeight.w400, color: c),
            ),
          ),
        ],
      ),
    );
  }
}

/// What a step is besides its name: held by their trip already, or where they are now ([strong]).
class StepSign extends StatelessWidget {
  const StepSign(this.text, {super.key, this.strong = false});

  final String text;
  final bool strong;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm - 1, vertical: 2),
    decoration: BoxDecoration(
      color: strong ? AppColors.primary : AppColors.primary.withValues(alpha: 0.12),
      borderRadius: AppRadii.pillAll,
    ),
    child: Text(
      text,
      style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: strong ? AppColors.onPrimary : AppColors.primary),
    ),
  );
}

class _Line extends StatelessWidget {
  const _Line(this.icon, this.text);

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, size: 16, color: AppColors.primary),
      const SizedBox(width: AppSpacing.sm),
      Expanded(
        child: Text(text, style: TextStyle(fontSize: 12.5, height: 1.35, color: AppColors.textPrimary)),
      ),
    ],
  );
}

class _More extends StatelessWidget {
  const _More({required this.open, required this.text, required this.onTap});

  final bool open;
  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: AppRadii.smAll,
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
      child: Row(
        children: [
          SizedBox(
            width: StepTile.size,
            child: AnimatedRotation(
              turns: open ? 0.5 : 0,
              duration: AppMotion.short,
              child: Icon(Iconsax.arrow_down_1, size: 16, color: AppColors.primary),
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Text(
            text,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.primary),
          ),
        ],
      ),
    ),
  );
}

/// What stands on the map.
class _Pill extends StatelessWidget {
  const _Pill({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: 6),
    decoration: BoxDecoration(
      color: AppColors.surface.withValues(alpha: 0.94),
      borderRadius: AppRadii.pillAll,
      boxShadow: const [BoxShadow(color: Color(0x26000000), blurRadius: 6, offset: Offset(0, 1))],
    ),
    child: child,
  );
}

class _Weather extends StatelessWidget {
  const _Weather(this.weather);

  final Map<String, Object?> weather;

  @override
  Widget build(BuildContext context) {
    final (low, high, rain) = (weather['min_c'], weather['max_c'], weather['rain_pct']);
    final text = [
      if (low is num && high is num) '${low.round()}–${high.round()}°',
      if (rain is num && rain >= 30) '${rain.round()}% rain',
    ].join('  ');
    if (text.isEmpty) return const SizedBox.shrink();
    return Semantics(
      label: '${weather['text'] ?? 'Weather'}, $text',
      excludeSemantics: true,
      child: _Pill(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(cardIcon(weather['icon']), size: 15, color: AppColors.primary),
            const SizedBox(width: 5),
            Text(
              text,
              style: TextStyle(fontSize: 12, height: 1.2, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
            ),
          ],
        ),
      ),
    );
  }
}

/// It is in the trip: the tick appears with a small jump.
class _Tick extends StatelessWidget {
  const _Tick({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0.6, end: 1),
    duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.long,
    curve: Curves.easeOutBack,
    builder: (_, v, child) => Transform.scale(scale: v, child: child),
    child: Icon(Iconsax.tick_circle, size: 22, color: color),
  );
}
