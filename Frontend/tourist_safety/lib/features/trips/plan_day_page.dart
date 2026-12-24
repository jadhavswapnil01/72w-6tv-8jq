// lib/features/trips/plan_day_page.dart
//
// A day of the trip that is still free, planned by Saarthi: the same card as in the chat, around what is booked on that day. Fuller, easier
// or with other places on a tap; it goes into the trip only when they say so.
import 'dart:async';

import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../core/net/connectivity_service.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/motion.dart';
import '../../utils/app_colors.dart';
import '../../widgets/app_page.dart';
import '../../widgets/loading_skeleton.dart';
import '../ai/assistant/chat_v2_api.dart';
import '../plans/day_plan.dart';
import '../plans/day_plan_card.dart';
import 'trip_plan.dart';

/// [spot]: the town they are in that day.
Future<void> openPlanDay(BuildContext context, DateTime day, TripSpot spot) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => PlanDayPage(day: day, spot: spot),
  ),
);

enum _Pace {
  easy('Easy', '3 places'),
  normal('Normal', '5 places'),
  full('Full', '7 places');

  const _Pace(this.label, this.line);

  final String label, line;
}

class PlanDayPage extends StatefulWidget {
  const PlanDayPage({super.key, required this.day, required this.spot});

  final DateTime day;
  final TripSpot spot;

  @override
  State<PlanDayPage> createState() => _PlanDayPageState();
}

class _PlanDayPageState extends State<PlanDayPage> {
  /// Null: as Saarthi knows them; the plan says which it was.
  _Pace? _pace;

  /// Places they have seen here and want others for.
  final _without = <String>{};
  DayCard? _card;
  DateTime? _since;
  String? _none;
  bool _asking = true;
  int _turn = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_ask());
  }

  Future<void> _ask() async {
    final turn = ++_turn;
    setState(() {
      _asking = true;
      _none = null;
    });
    DayCard? card;
    String? none;
    try {
      final got = await ChatV2Api.instance.send(
        'POST',
        '/v2/plan/day',
        body: {
          'date': wireDay(widget.day),
          'city_id': ?widget.spot.cityId,
          'city': widget.spot.city ?? widget.spot.name,
          'pace': ?_pace?.name,
          'without': _without.take(60).toList(),
          'fill': true,
        },
      );
      final made = got is Map ? got['card'] : null;
      if (made is Map) card = made.cast<String, Object?>();
      final notes = got is Map ? (got['notes'] as List? ?? const []) : const [];
      if (card == null) none = notes.isEmpty ? 'No plan came together for this day.' : '${notes.first}';
    } on ChatV2Exception catch (e) {
      debugPrint('[trip] day not planned: $e');
      none = e.status == 404 ? 'This town is not in the guide yet.' : 'Saarthi could not plan this day just now.';
    } catch (e) {
      debugPrint('[trip] day not planned: $e');
      none = ConnectivityService.instance.current.offline ? 'Planning a day needs the internet.' : 'Saarthi could not be reached.';
    }
    if (!mounted || turn != _turn) return;
    setState(() {
      _asking = false;
      _none = none;
      if (card == null) return;
      _card = card;
      _since = DateTime.now();
    });
  }

  void _others() {
    final card = _card;
    if (card == null) return;
    _without.addAll([
      for (final s in daysOf(card).first.steps)
        if (s.isNew) s.name,
    ]);
    unawaited(_ask());
  }

  @override
  Widget build(BuildContext context) => AppPage(
    title: dayText(widget.day),
    fallbackRoute: Routes.trip,
    bodyBuilder: (context, inset) => SingleChildScrollView(
      padding: inset,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'A day in ${widget.spot.city ?? widget.spot.name}',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, height: 1.25, color: AppColors.textPrimary),
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            children: [
              for (final p in _Pace.values)
                ChoiceChip(
                  showCheckmark: false,
                  label: Text(p.label),
                  tooltip: 'About ${p.line}',
                  selected: (_pace?.name ?? (_card?['asked'] as Map?)?['pace'] ?? _Pace.normal.name) == p.name,
                  onSelected: (_) {
                    _pace = p;
                    unawaited(_ask());
                  },
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          SwapFade(
            child: KeyedSubtree(key: ValueKey((_turn, _asking)), child: _body()),
          ),
        ],
      ),
    ),
  );

  Widget _body() {
    if (_asking) return const _Planning();
    if (_none case final none?) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PointLine(icon: Iconsax.info_circle, text: none),
          const SizedBox(height: AppSpacing.sm),
          FilledButton.tonal(onPressed: _ask, child: const Text('Try again')),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DayPlanCard(card: _card!, since: _since, onChanged: (card, {summary}) => setState(() => _card = card)),
        const SizedBox(height: AppSpacing.sm),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(onPressed: _others, icon: const Icon(Iconsax.magic_star, size: 18), label: const Text('Show other places')),
        ),
      ],
    );
  }
}

/// The card's own shape while the day is worked out.
class _Planning extends StatelessWidget {
  const _Planning();

  @override
  Widget build(BuildContext context) => LoadingSkeleton(
    child: Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadii.lgAll,
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            height: 130,
            decoration: BoxDecoration(color: AppColors.border, borderRadius: AppRadii.mdAll),
          ),
          const SizedBox(height: AppSpacing.md),
          const Text('A day in the old town', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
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
  );
}
