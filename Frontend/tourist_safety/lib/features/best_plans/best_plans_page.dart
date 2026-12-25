// lib/features/best_plans/best_plans_page.dart
//
// Ready trip plans of a town: the best of it, its themes, a rainy day. Then the tours and cars sold there, and a poster to photograph.
import 'dart:async';

import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saarthi_core/saarthi_core.dart';

import '../../app/theme/tokens.dart';
import '../../core/net/connectivity_service.dart';
import '../../core/places/free_picture.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/motion.dart';
import '../../utils/app_colors.dart';
import '../../widgets/app_page.dart';
import '../../widgets/loading_skeleton.dart';
import '../ai/assistant/chat_v2_api.dart';
import '../near/near_row.dart' show NearCredit;
import '../trips/trip_api.dart';
import '../trips/trip_plan.dart';
import '../trips/trip_towns.dart';
import 'best_plan_page.dart';
import 'best_plans.dart';
import 'offer_card.dart';
import 'plan_parts.dart';
import 'poster_page.dart';

/// Where they are, as last known; asks nobody.
Future<(double, double)?> lastPlace() async {
  try {
    final at = await SaarthiCore.getLastEstimate();
    return at == null ? null : (at.lat, at.lon);
  } catch (e) {
    debugPrint('[plans] no position: $e');
    return null;
  }
}

/// The towns their trip goes to from today on, in its order. Those they named and those they sleep in come before what a bus only stops at.
List<PlanTown> townsOf(TripPlan? trip, DateTime now) {
  final out = <PlanTown>[], items = trip?.items ?? const <TripItem>[];
  void take(Iterable<TripItem> its) {
    for (final i in its) {
      final end = tripDay(i.end ?? i.start), spot = i.spot;
      if (end != null && daysBetween(now, end) < 0) continue;
      final name = i.isTown ? spot?.name : townName(spot);
      if (name == null || out.any((t) => t.id != null && t.id == spot!.cityId || plainName(t.name) == plainName(name))) continue;
      out.add((id: spot!.cityId, name: name));
    }
  }

  take(items.where((i) => i.isTown || i.kind == ItemKind.stay));
  if (out.length < 2) take(items);
  return out.take(8).toList();
}

class BestPlansPage extends StatefulWidget {
  const BestPlansPage({super.key, this.cityId, this.city, this.day});

  final int? cityId;
  final String? city;

  /// The day of the trip it is opened for.
  final DateTime? day;

  @override
  State<BestPlansPage> createState() => _BestPlansPageState();
}

class _BestPlansPageState extends State<BestPlansPage> {
  /// Null: where they are.
  late PlanTown? _town = widget.cityId == null && widget.city == null ? null : (id: widget.cityId, name: widget.city ?? '');
  var _towns = <PlanTown>[];
  TripPlan? _plan;
  TownPlans? _all;
  String? _none;
  int _turn = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    unawaited(_trip());
  }

  Future<void> _trip() async {
    final trip = (await TripApi.instance.kept())?.plan;
    if (!mounted) return;
    setState(() {
      _plan = trip;
      _towns = townsOf(trip, DateTime.now());
    });
  }

  /// The day a plan of this town is for: the one the page was opened for, else the first of the trip with some hours there.
  DateTime? get _day {
    final town = _all?.town ?? _town, plan = _plan, today = DateUtils.dateOnly(DateTime.now());
    if (widget.day != null && (town == null || plainName(town.name) == plainName(widget.city))) return widget.day;
    return town == null || plan == null ? null : dayIn(plan, town: town.name, cityId: town.id, from: today);
  }

  Future<void> _load({bool fresh = false}) async {
    final turn = ++_turn;
    setState(() => _none = null);
    TownPlans? all;
    String? none;
    try {
      final at = _town == null ? await lastPlace() : null;
      all = await BestPlansApi.instance.list(town: _town, at: at, fresh: fresh);
      if (all.plans.isEmpty) {
        none = all.town == null
            ? 'Saarthi does not know which town you are in. Pick one of your trip, or ask in the chat.'
            : 'No plans for ${all.town!.name} yet: its guide is still being written.';
      }
    } on ChatV2Exception catch (e) {
      debugPrint('[plans] no list: $e');
      none = e.message;
    } catch (e) {
      debugPrint('[plans] no list: $e');
      none = ConnectivityService.instance.current.offline ? 'Trip plans need the internet.' : 'Saarthi could not be reached.';
    }
    if (!mounted || turn != _turn) return;
    setState(() {
      _all = all ?? _all;
      _none = none;
    });
  }

  void _pick(PlanTown t) {
    setState(() {
      _town = t;
      _all = null;
    });
    unawaited(_load());
  }

  bool _isOn(PlanTown t) {
    final on = _all?.town ?? _town;
    return on != null && (t.id != null && t.id == on.id || t.name.toLowerCase() == on.name.toLowerCase());
  }

  @override
  Widget build(BuildContext context) {
    final name = _all?.town?.name ?? _town?.name;
    return AppPage(
      title: name == null || name.isEmpty ? 'Trip plans' : 'Trip plans, $name',
      onRefresh: () => _load(fresh: true),
      bodyBuilder: (context, inset) => ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: inset,
        children: [
          if (_towns.length > 1 || _towns.length == 1 && !_isOn(_towns.single)) ...[
            Wrap(
              spacing: AppSpacing.sm,
              children: [
                for (final t in _towns) ChoiceChip(showCheckmark: false, label: Text(t.name), selected: _isOn(t), onSelected: (_) => _pick(t)),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          SwapFade(
            child: KeyedSubtree(key: ValueKey((_turn, _all == null, _none)), child: _body()),
          ),
        ],
      ),
    );
  }

  Widget _body() {
    final all = _all;
    if (all == null && _none == null) return const _Waiting();
    if (all == null || all.plans.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PointLine(icon: Iconsax.info_circle, text: _none ?? 'No plans yet.', maxLines: 4),
          const SizedBox(height: AppSpacing.sm),
          FilledButton.tonal(onPressed: () => unawaited(_load(fresh: true)), child: const Text('Try again')),
          const SizedBox(height: AppSpacing.xl),
          _Poster(town: all?.town ?? _town),
        ],
      );
    }
    var order = 0;
    return EntranceScope(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (all.holiday case final h?) ...[VerdictLine(h), const SizedBox(height: AppSpacing.md)],
          for (final p in all.plans)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.md),
              child: Entrance(order: order++, child: PlanTile(p, day: _day)),
            ),
          if (all.plans.any((p) => p.stops.any((s) => s.picture != null))) const NearCredit(FreePicture.source),
          if (all.offers.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xl),
            const OffersHead('Tours and cars'),
            for (final o in all.offers)
              OfferCard(o, town: all.town?.name, onOwn: o.known.length < 2 ? null : () => openOwnDay(context, o.title, o.known, all.town!, day: _day)),
          ],
          const SizedBox(height: AppSpacing.lg),
          _Poster(town: all.town),
        ],
      ),
    );
  }
}

/// The heading over what is sold, with for how many it is worked out.
class OffersHead extends StatelessWidget {
  const OffersHead(this.title, {super.key, this.from = 'their own pages'});

  final String title, from;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.sm),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
              ),
            ),
            const PeopleStepper(),
          ],
        ),
        Text('Read from $from. Ask for the price before you pay.', style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
        const SizedBox(height: AppSpacing.xs),
      ],
    ),
  );
}

/// The way to a poster on a wall.
class _Poster extends StatelessWidget {
  const _Poster({this.town});

  final PlanTown? town;

  @override
  Widget build(BuildContext context) => Material(
    color: AppColors.primary.withValues(alpha: 0.08),
    borderRadius: AppRadii.lgAll,
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: () => unawaited(readPoster(context, town: town)),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Row(
          children: [
            const IconDisc(Iconsax.scan, size: 44),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Seen a poster of a tour?',
                    style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                  ),
                  Text(
                    'Photograph it: Saarthi reads it and makes a day of it',
                    style: TextStyle(fontSize: 12.5, height: 1.35, color: AppColors.textSecondary),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: AppColors.textSecondary),
          ],
        ),
      ),
    ),
  );
}

/// Two tiles in their own shape while the list comes.
class _Waiting extends StatelessWidget {
  const _Waiting();

  @override
  Widget build(BuildContext context) => LoadingSkeleton(
    child: Column(
      children: [
        for (var i = 0; i < 2; i++)
          Container(
            margin: const EdgeInsets.only(bottom: AppSpacing.md),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: AppRadii.lgAll,
              border: Border.all(color: AppColors.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(height: 156, color: AppColors.border),
                const Padding(
                  padding: EdgeInsets.all(AppSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('The best of the town', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800)),
                      SizedBox(height: AppSpacing.xs),
                      Text('6 places  ·  9:00 am to 8:00 pm'),
                      SizedBox(height: AppSpacing.sm),
                      Text('The old palace, a garden, the lake'),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}
