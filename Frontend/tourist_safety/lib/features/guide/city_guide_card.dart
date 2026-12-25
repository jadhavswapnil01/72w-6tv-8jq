import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:saarthi_core/saarthi_core.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../utils/app_colors.dart';
import '../ai/rag/city_guides_service.dart';
import '../../core/ui/glance.dart';
import '../ai/assistant/chat_cards.dart' show cardIcon;
import '../home/trip_today_card.dart' show pickTripFocus, TripPhase;
import '../trips/trip_api.dart';
import '../trips/trip_plan.dart';
import 'arrival_screen.dart' show ArrivalMemory;
import 'city_pack.dart';

/// Home's way into the offline guide that matters now: the city the traveller is in, else the
/// one their trip is at today or goes to next. Nothing shows until such a guide is on the phone.
class CityGuideCard extends StatefulWidget {
  const CityGuideCard({super.key, required this.trip});

  /// The trip's stops (null while loading).
  final List<Map<String, dynamic>>? trip;

  @override
  State<CityGuideCard> createState() => _CityGuideCardState();
}

class _CityGuideCardState extends State<CityGuideCard> {
  ({CityPack pack, String kicker, bool arrival})? _pick;
  final _packs = CityGuidesService.instance.packsChanged;

  @override
  void initState() {
    super.initState();
    _packs.addListener(_refresh);
    _refresh();
  }

  @override
  void didUpdateWidget(CityGuideCard old) {
    super.didUpdateWidget(old);
    if (!identical(old.trip, widget.trip)) _refresh();
  }

  @override
  void dispose() {
    _packs.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() => unawaited(
    _choose()
        .catchError((Object _) => null)
        .then((p) {
          if (mounted) setState(() => _pick = p);
        }),
  );

  /// The first journey of the trip leaves from this town: nobody arrives at home.
  Future<bool> _setsOutFrom(CityPack here) async {
    final legs = [
      for (final i in (await TripApi.instance.kept())?.plan.items ?? const <TripItem>[])
        if (i.kind == ItemKind.travel && i.start != null) i,
    ]..sort((a, b) => a.start!.compareTo(b.start!));
    final from = legs.firstOrNull?.from;
    return from != null && from.placed && here.covers(from.lat!, from.lng!, marginKm: 10);
  }

  Future<({CityPack pack, String kicker, bool arrival})?> _choose() async {
    final packs = CityPacks.instance;
    try {
      final at = await SaarthiCore.getLastEstimate();
      if (at != null) {
        final here = await packs.near(at.lat, at.lon, withinKm: 25);
        if (here != null) {
          final now = DateTime.now();
          final onTrip = (widget.trip ?? const []).any((st) {
            final (lat, lng) = (st['latitude'], st['longitude']);
            final since = DateTime.tryParse('${st['date_range_start']}');
            return lat is num && lng is num && !(since?.isAfter(now) ?? false) && here.covers(lat.toDouble(), lng.toDouble(), marginKm: 10);
          });
          final arrival = !await _setsOutFrom(here) && await ArrivalMemory.offer(here.id, onTrip: onTrip);
          return (pack: here, kicker: 'You are in', arrival: arrival);
        }
      }
    } catch (_) {}
    final stops = widget.trip;
    if (stops == null || stops.isEmpty) return null;
    final focus = pickTripFocus(stops, DateTime.now());
    if (focus == null) return null;
    final stop = focus.stop;
    final kicker = focus.phase == TripPhase.now
        ? 'On your trip today'
        : focus.daysUntil <= 1
        ? 'Tomorrow on your trip'
        : 'In ${focus.daysUntil} days on your trip';
    final lat = stop['latitude'], lng = stop['longitude'];
    if (lat is num && lng is num) {
      final p = await packs.near(lat.toDouble(), lng.toDouble());
      if (p != null) return (pack: p, kicker: kicker, arrival: false);
    }
    for (final key in ['city', 'name']) {
      final n = stop[key];
      if (n is String) {
        final p = await packs.named(n);
        if (p != null) return (pack: p, kicker: kicker, arrival: false);
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final pick = _pick;
    return AnimatedSize(
      duration: AppMotion.medium,
      curve: AppMotion.standard,
      alignment: Alignment.topCenter,
      child: pick == null
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.only(top: AppSpacing.md),
              child: pick.arrival
                  ? ArrivalHomeCard(
                      pack: pick.pack,
                      onOpen: () async {
                        await context.push(Routes.arrival(pick.pack.id));
                        _refresh();
                      },
                      onGuide: () => context.push(Routes.cityGuide(pick.pack.id)),
                      onLater: () async {
                        await ArrivalMemory.opened(pick.pack.id);
                        _refresh();
                      },
                    )
                  : _Card(
                      pack: pick.pack,
                      kicker: pick.kicker,
                      onOpen: () => context.push(Routes.cityGuide(pick.pack.id)),
                    ),
            ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.pack, required this.kicker, required this.onOpen});

  final CityPack pack;
  final String kicker;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final kinds = {for (final s in pack.services) s.category};
    final has = [
      if (pack.places.isNotEmpty) '${pack.places.length} places',
      if (kinds.contains('hospital')) 'hospitals',
      if (kinds.contains('police')) 'police',
      if (pack.sections.any((s) => s.slug == 'safety')) 'safety tips',
    ];
    return Semantics(
      button: true,
      label: '$kicker ${pack.name}. Open the offline city guide.',
      excludeSemantics: true,
      child: Material(
        color: scheme.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.lgAll,
          side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.12),
                    borderRadius: AppRadii.mdAll,
                  ),
                  child: Icon(Iconsax.book_1, color: AppColors.primary, size: 22),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        kicker.toUpperCase(),
                        style: TextStyle(
                          fontSize: 10.5,
                          letterSpacing: 0.6,
                          fontWeight: FontWeight.w700,
                          color: AppColors.primary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${pack.name} city guide',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        has.isEmpty ? 'Works without internet' : 'Offline: ${has.join(', ')}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                ),
                Icon(Iconsax.arrow_right_3, size: 18, color: AppColors.textSecondary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Just arrived: the one thing to know, the first step and the first thing to watch out for, with
/// the way into the whole brief.
class ArrivalHomeCard extends StatelessWidget {
  const ArrivalHomeCard({super.key, required this.pack, required this.onOpen, required this.onGuide, required this.onLater});

  final CityPack pack;
  final VoidCallback onOpen;
  final VoidCallback onGuide;
  final VoidCallback onLater;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final b = pack.arrival;
    final step = b?.firstSteps.firstOrNull;
    final watch = b?.watchOut.firstOrNull;
    final fare = b?.fares.firstOrNull;
    return Container(
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.sm, AppSpacing.md),
      decoration: BoxDecoration(
        borderRadius: AppRadii.lgAll,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.primary.withValues(alpha: 0.16), scheme.surfaceContainer],
        ),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const IconDisc(Icons.flight_land_outlined, size: 40),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'JUST ARRIVED',
                      style: TextStyle(
                        fontSize: 10.5,
                        letterSpacing: 0.6,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primary,
                      ),
                    ),
                    Text(
                      'Welcome to ${pack.name}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Not now',
                onPressed: onLater,
                icon: Icon(Icons.close_rounded, size: 20, color: AppColors.textSecondary),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (b != null && b.headline.isNotEmpty)
                  PointLine(icon: Icons.lightbulb_outline, text: b.headline)
                else if (fare != null)
                  PointLine(icon: cardIcon(fare.icon), text: '${fare.label}: ${fare.value}'),
                if (step != null) PointLine(icon: cardIcon(step.icon), text: step.text),
                if (watch != null) PointLine(icon: cardIcon(watch.icon), text: watch.text, color: AppColors.warningText),
                if (step == null && watch == null)
                  const PointLine(icon: Icons.call_outlined, text: 'Getting around, emergency numbers and help nearby'),
              ],
            ),
          ),
          Row(
            children: [
              FilledButton.icon(
                onPressed: onOpen,
                icon: const Icon(Iconsax.flash_1, size: 16),
                label: const Text('Arrival brief'),
              ),
              const SizedBox(width: AppSpacing.xs),
              TextButton(onPressed: onGuide, child: const Text('City guide')),
            ],
          ),
        ],
      ),
    );
  }
}
