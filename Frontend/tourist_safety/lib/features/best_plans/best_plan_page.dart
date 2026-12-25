// lib/features/best_plans/best_plan_page.dart
//
// One ready plan, worked out for the day they choose: the week around it, half a day, one or two, with parents or children, the day itself
// (the same card as in the chat: map, times, edit, "Add to my trip"), and who sells it. It changes nothing in the trip until it is added.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../core/net/connectivity_service.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/motion.dart';
import '../../core/ui/place_picture.dart';
import '../../utils/app_colors.dart';
import '../../widgets/app_page.dart';
import '../../widgets/loading_skeleton.dart';
import '../ai/assistant/assistant_screen.dart';
import '../ai/assistant/chat_v2_api.dart';
import '../feedback/helpful_bar.dart';
import '../feedback/thumbs.dart';
import '../plans/day_plan.dart';
import '../plans/day_plan_card.dart';
import '../trips/trip_api.dart';
import '../trips/trip_plan.dart';
import '../trips/trip_towns.dart';
import 'best_plans.dart';
import 'best_plans_page.dart' show OffersHead, lastPlace;
import 'offer_card.dart';
import 'plan_parts.dart';

/// The places of a tour or a poster as a day of their own.
/// [day]: when the trip is in that town. [unknown]: what is not on the map, so that it does not vanish without a word.
Future<void> openOwnDay(BuildContext context, String title, List<PlanPlace> stops, PlanTown town, {DateTime? day, List<String> unknown = const []}) =>
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => BestPlanPage.own(title: title, stops: stops, town: town, day: day, unknown: unknown),
      ),
    );

class BestPlanPage extends StatefulWidget {
  const BestPlanPage({super.key, required this.id, this.plan, this.day}) : title = null, stops = null, town = null, unknown = const [];

  const BestPlanPage.own({super.key, required String this.title, required List<PlanPlace> this.stops, required PlanTown this.town, this.day, this.unknown = const []})
    : id = 0,
      plan = null;

  final int id;

  /// As the list had it: drawn at once.
  final ReadyPlan? plan;

  /// A day past given places instead of a ready plan.
  final String? title;
  final List<PlanPlace>? stops;
  final PlanTown? town;

  /// The day it is opened for.
  final DateTime? day;
  final List<String> unknown;

  @override
  State<BestPlanPage> createState() => _BestPlanPageState();
}

class _BestPlanPageState extends State<BestPlanPage> {
  bool get _own => widget.stops != null;

  /// Null: the server takes today, or tomorrow when today is late.
  late DateTime? _day = widget.day ?? (_own ? DateUtils.dateOnly(DateTime.now()).add(const Duration(days: 1)) : null);
  TripPlan? _trip;
  PlanLength _length = PlanLength.day;
  PlanFor _whom = PlanFor.everyone;
  PlanForDay? _made;
  DayCard? _card;
  DateTime? _since;
  String? _none;
  bool _asking = true;
  int _turn = 0;

  /// They changed the day themselves: it is not thrown away without a word.
  bool _touched = false;

  @override
  void initState() {
    super.initState();
    unawaited(_ask());
    unawaited(TripApi.instance.kept().then((v) => mounted ? setState(() => _trip = v?.plan) : null));
  }

  /// The town the trip has them in on this day, when it is another one.
  String? get _elsewhere {
    final town = widget.town ?? _made?.town, day = _day, trip = _trip;
    if (town == null || day == null || trip == null || dayIn(trip, town: town.name, cityId: town.id, from: day) == day) return null;
    final there = townName(townOn(trip, day)), days = [for (final i in trip.items) ...[?tripDay(i.start), ?tripDay(i.end)]]..sort();
    if (there == null || plainName(there) == plainName(town.name) || days.isEmpty || day.isBefore(days.first) || day.isAfter(days.last)) return null;
    return there;
  }

  Future<void> _ask() async {
    final turn = ++_turn;
    setState(() {
      _asking = true;
      _none = null;
    });
    PlanForDay? made;
    String? none;
    try {
      final api = BestPlansApi.instance;
      made = _own
          ? await api.of(widget.stops!, widget.town!, _day!, whom: _whom)
          : await api.one(widget.id, day: _day, length: _length, whom: _whom, at: await lastPlace());
      none = made.none;
    } on ChatV2Exception catch (e) {
      debugPrint('[plans] not worked out: $e');
      none = e.status == 404 ? 'This plan is not there any more.' : e.message;
    } catch (e) {
      debugPrint('[plans] not worked out: $e');
      none = ConnectivityService.instance.current.offline ? 'Working out a day needs the internet.' : 'Saarthi could not be reached.';
    }
    if (!mounted || turn != _turn) return;
    setState(() {
      _asking = false;
      _none = none;
      if (made == null) return;
      _made = made;
      _touched = false;
      _card = made.card;
      _since = DateTime.now();
      _day = daysOf(made.card ?? const {}).firstOrNull?.date ?? _day;
    });
  }

  /// Another day, another length: worked out again. What they changed by hand goes, so they are asked.
  Future<void> _change(VoidCallback set) async {
    HapticFeedback.selectionClick();
    if (_touched) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Work the day out again?'),
          content: const Text('Your own changes to it go.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep mine')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Work it out')),
          ],
        ),
      );
      if (yes != true || !mounted) return;
    }
    setState(set);
    await _ask();
  }

  Future<void> _otherDay() async {
    final today = DateUtils.dateOnly(DateTime.now());
    final day = await showDatePicker(
      context: context,
      helpText: 'Which day?',
      initialDate: _day ?? today,
      firstDate: today,
      lastDate: today.add(const Duration(days: 365)),
    );
    if (day != null && mounted) await _change(() => _day = day);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.plan, made = _made;
    final title = widget.title ?? p?.title ?? made?.title ?? 'Trip plan';
    final week = made?.week ?? const [], day = _day;
    final inWeek = day != null && week.any((d) => daysBetween(d.day, day) == 0);
    return AppPage(
      title: title,
      fallbackRoute: Routes.plans,
      bodyBuilder: (context, inset) => ListView(
        padding: inset,
        children: [
          if (p != null && p.stops.any((s) => s.picture != null)) ...[
            ClipRRect(
              borderRadius: AppRadii.lgAll,
              child: SizedBox(
                height: 176,
                child: PlanPictures(
                  p.stops,
                  icon: p.icon,
                  onTap: (s) => unawaited(showPlacePhotos(context, s.photos, free: s.picture)),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          Row(
            children: [
              Expanded(
                child: Text(
                  day == null || inWeek ? 'Which day' : dayWords(day, DateTime.now()),
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                ),
              ),
              TextButton.icon(
                onPressed: () => unawaited(_otherDay()),
                icon: const Icon(Iconsax.calendar_1, size: 17),
                label: const Text('Other day'),
              ),
            ],
          ),
          if (week.isNotEmpty) ...[
            WeekStrip(week: week, chosen: day, onChoose: (d) => unawaited(_change(() => _day = d))),
            const SizedBox(height: AppSpacing.md),
          ],
          if (made?.verdict case final v?) ...[
            SwapFade(
              alignment: Alignment.centerLeft,
              child: VerdictLine(key: ValueKey(v.text), v, onOther: (d) => unawaited(_change(() => _day = d)), maxLines: 3),
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          if (_elsewhere case final there?) PointLine(icon: Iconsax.info_circle, text: 'On ${dayText(day!)} your trip is in $there', maxLines: 2),
          if (widget.unknown.isNotEmpty) PointLine(icon: Iconsax.location_cross, text: 'Not on the map: ${widget.unknown.join(', ')}', maxLines: 3),
          if (!_own) _Choice(values: PlanLength.values, on: _length, label: (v) => v.label, onPick: (v) => unawaited(_change(() => _length = v))),
          _Choice(values: PlanFor.values, on: _whom, label: (v) => v.label, onPick: (v) => unawaited(_change(() => _whom = v))),
          const SizedBox(height: AppSpacing.sm),
          _theDay(),
          if (made != null && _card != null) ...[
            const SizedBox(height: AppSpacing.sm),
            HelpfulBar(
              place: SmartPlace.plan,
              subject: '${widget.id}.$title.${_length.name}.${_day?.toIso8601String().split('T').first}',
              about: widget.id == 0 ? null : '${widget.id}',
              label: 'Is this a good day?',
              shown: () => {
                'plan': title,
                'town': made.town?.name,
                'length': _length.name,
                'with': _whom.name,
                'changed': _touched,
                'stops': [
                  for (final d in daysOf(_card ?? const {}))
                    for (final s in d.steps) '${clockOf(s.start)} ${s.name}',
                ],
              },
            ),
            const SizedBox(height: AppSpacing.lg),
            ..._ways(made),
          ],
        ],
      ),
    );
  }

  Widget _theDay() {
    final card = _card;
    if (card == null && _asking) return const _Working();
    if (_none case final none? when !_asking) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PointLine(icon: Iconsax.info_circle, text: none, maxLines: 4),
          const SizedBox(height: AppSpacing.sm),
          FilledButton.tonal(onPressed: _ask, child: const Text('Try again')),
        ],
      );
    }
    if (card == null) return const _Working();
    // The day that stands there stays until the new one is ready: nothing jumps.
    return IgnorePointer(
      ignoring: _asking,
      child: AnimatedOpacity(
        duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.medium,
        opacity: _asking ? 0.45 : 1,
        child: Semantics(
          label: _asking ? 'Working out the day' : null,
          child: DayPlanCard(
            key: ValueKey(_since),
            card: card,
            since: _since,
            onChanged: (card, {summary}) => setState(() {
              _touched = _touched || !(summary ?? '').startsWith('Put the day plan');
              _card = card;
            }),
          ),
        ),
      ),
    );
  }

  /// Who takes them there, or the question that finds it out.
  List<Widget> _ways(PlanForDay made) {
    final places = [
      for (final d in daysOf(_card ?? const {}))
        for (final s in d.steps)
          if (s.raw['place_id'] != null) s,
    ].length;
    final town = made.town?.name ?? 'this town';
    return [
      if (made.offers.isNotEmpty) ...[
        const OffersHead('Who takes you there'),
        for (final o in made.offers) OfferCard(o, town: made.town?.name, day: _day, of: places),
      ],
      Material(
        color: AppColors.primary.withValues(alpha: 0.08),
        borderRadius: AppRadii.lgAll,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => AssistantScreen.ask(context, 'What does a cab or auto for the whole day cost in $town?'),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Row(
              children: [
                const IconDisc(Icons.local_taxi_outlined, size: 40),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Text(
                    'What is a fair price for a cab for the day?',
                    style: TextStyle(fontSize: 14, height: 1.3, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: AppColors.textSecondary),
              ],
            ),
          ),
        ),
      ),
    ];
  }
}

/// Three choices side by side, of which one holds.
class _Choice<T> extends StatelessWidget {
  const _Choice({required this.values, required this.on, required this.label, required this.onPick});

  final List<T> values;
  final T on;
  final String Function(T) label;
  final ValueChanged<T> onPick;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.sm),
    child: Material(
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.mdAll,
        side: BorderSide(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        children: [
          for (final v in values)
            Expanded(
              child: Semantics(
                button: true,
                selected: v == on,
                child: InkWell(
                  onTap: v == on ? null : () => onPick(v),
                  child: AnimatedContainer(
                    duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.short,
                    constraints: const BoxConstraints(minHeight: 44),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs, vertical: AppSpacing.sm),
                    color: v == on ? AppColors.primary.withValues(alpha: 0.14) : AppColors.primary.withValues(alpha: 0),
                    child: Text(
                      label(v),
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 13.5, fontWeight: v == on ? FontWeight.w700 : FontWeight.w500, color: AppColors.textPrimary),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

/// The card's own shape while the day is worked out.
class _Working extends StatelessWidget {
  const _Working();

  @override
  Widget build(BuildContext context) => LoadingSkeleton(
    child: Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadii.lgAll,
        border: Border.all(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(height: 150, color: AppColors.border),
          Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('A day in the old town', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800)),
                for (final n in const ['The old palace', 'A garden by the lake', 'Lunch near there', 'The evening market'])
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.md),
                    child: Row(
                      children: [
                        const IconDisc(Iconsax.location, size: 46),
                        const SizedBox(width: AppSpacing.md),
                        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(n), const Text('9:30 to 11:00 am')]),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
