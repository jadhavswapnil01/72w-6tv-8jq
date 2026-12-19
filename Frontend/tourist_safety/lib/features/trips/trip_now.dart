import 'dart:async';

import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart' show IconDisc;
import '../../utils/app_colors.dart';
import '../ai/assistant/assistant_screen.dart';
import '../guide/city_pack.dart';
import '../guide/guide_sheets.dart' show placeIcon, showPlaceSheet;
import '../home/explore_card.dart' show DayPart, dayPartOf, goodNow, kmLabel, pickExplorePlaces;
import '../onboarding/travel_style.dart';
import 'trip_next_up.dart';
import 'trip_plan.dart';

/// The top of the Trip tab: where the traveller is in the trip right now (the stop under way, or the next one),
/// what is worth doing around it, and what must not be missed there. The whole plan follows below it.
class TripNowSection extends StatefulWidget {
  const TripNowSection({super.key, required this.plan, this.clock});

  final TripPlan plan;

  /// For tests.
  final DateTime Function()? clock;

  @override
  State<TripNowSection> createState() => _TripNowSectionState();
}

class _TripNowSectionState extends State<TripNowSection> {
  CityPack? _pack;
  List<(PackPlace, double)> _todo = const [];
  List<(PackPlace, double)> _must = const [];
  String? _forKey;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  /// The stop that is on now (a visit, a stay, a journey under way), else the next one.
  ({TripItem item, bool now})? _focus() {
    final now = _now();
    TripItem? on;
    for (final it in widget.plan.items) {
      final s = tripTime(it.start), e = tripTime(it.end);
      if (s == null) continue;
      final end = e ?? s.add(const Duration(hours: 2));
      if (!s.isAfter(now) && end.isAfter(now)) on = it;
    }
    if (on != null) return (item: on, now: true);
    final next = nextItem(widget.plan.items, now);
    return next == null ? null : (item: next, now: false);
  }

  @override
  void initState() {
    super.initState();
    unawaited(_find());
  }

  @override
  void didUpdateWidget(TripNowSection old) {
    super.didUpdateWidget(old);
    unawaited(_find());
  }

  Future<void> _find() async {
    final f = _focus();
    final spot = f?.item.spot;
    final key = '${f?.item.id}:${spot?.lat}:${spot?.lng}';
    if (key == _forKey) return;
    _forKey = key;
    if (spot == null) {
      if (mounted) {
        setState(() {
          _pack = null;
          _todo = const [];
          _must = const [];
        });
      }
      return;
    }
    CityPack? pack;
    if (spot.lat != null && spot.lng != null) pack = await CityPacks.instance.near(spot.lat!, spot.lng!, withinKm: 25);
    if (pack == null && spot.city != null) pack = await CityPacks.instance.named(spot.city!);
    if (!mounted || key != _forKey) return;
    final lat = spot.lat ?? pack?.lat, lng = spot.lng ?? pack?.lng;
    if (pack == null || lat == null || lng == null) {
      setState(() {
        _pack = null;
        _todo = const [];
        _must = const [];
      });
      return;
    }
    final part = dayPartOf(_now());
    final around = pickExplorePlaces(pack, lat, lng, part, limit: 10, maxKm: 12, interests: TravelStyle.interests);
    // Must-see: the sights and heritage of the place, whatever the hour.
    final sights = pickExplorePlaces(pack, lat, lng, DayPart.midday, limit: 24, maxKm: 40)
        .where((p) => const {'heritage', 'viewpoint', 'sight', 'museum', 'nature', 'religious', 'park'}.contains(p.$1.category))
        .toList();
    setState(() {
      _pack = pack;
      _todo = around.take(4).toList();
      final taken = {for (final p in _todo) p.$1.id};
      _must = [for (final p in sights) if (!taken.contains(p.$1.id)) p].take(5).toList();
    });
  }

  @override
  Widget build(BuildContext context) {
    final f = _focus();
    if (f == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final item = f.item;
    final spot = item.spot;
    final where = spot?.name ?? item.label;
    final city = spot?.city;
    final travel = item.kind == ItemKind.travel;
    final stay = item.kind == ItemKind.stay;
    final start = tripTime(item.start);
    final heading = f.now
        ? (travel ? 'On the way' : (stay ? 'You are staying at' : 'You are at'))
        : 'Next up${start == null ? '' : '  ·  ${untilText(start, _now())}'}';
    final part = dayPartOf(_now());
    final pack = _pack;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Now.
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(AppSpacing.lg),
          decoration: BoxDecoration(
            borderRadius: AppRadii.lgAll,
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [AppColors.primary.withValues(alpha: 0.16), AppColors.primary.withValues(alpha: 0.05)],
            ),
            border: Border.all(color: AppColors.primary.withValues(alpha: 0.25)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: f.now ? const Color(0xFF0E9F6E) : AppColors.primary),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    heading,
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: AppColors.primary, letterSpacing: 0.2),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              Row(
                children: [
                  Icon(item.kind.icon, size: 26, color: AppColors.primary),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          where,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, height: 1.15),
                        ),
                        if (city != null || start != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              [?city, if (start != null) whenText(item.start)].join('  ·  '),
                              style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  if (spot?.lat != null && spot?.lng != null)
                    FilledButton.icon(
                      onPressed: () => launchUrl(
                        Uri.https('www.google.com', '/maps/dir/', {'api': '1', 'destination': '${spot!.lat},${spot.lng}'}),
                        mode: LaunchMode.externalApplication,
                      ),
                      icon: const Icon(Iconsax.routing_2, size: 17),
                      label: const Text('Directions'),
                    ),
                  OutlinedButton.icon(
                    onPressed: () => AssistantScreen.ask(
                      context,
                      'What should I do around $where${city == null ? '' : ', $city'} ${part == DayPart.night ? 'tonight' : 'now'}?',
                    ),
                    icon: const Icon(Iconsax.magic_star, size: 17),
                    label: const Text('Ask Saarthi'),
                  ),
                ],
              ),
            ],
          ),
        ),

        // Things to do around it.
        if (_todo.isNotEmpty && pack != null) ...[
          _Heading(icon: Iconsax.activity, title: 'To do around ${spot?.name ?? pack.name}', note: _partLabel(part)),
          for (final (p, km) in _todo)
            _PlaceRow(place: p, km: km, good: goodNow(p.category, part), onTap: () => showPlaceSheet(context, pack: pack, place: p, km: km)),
        ] else if (spot != null && pack == null) ...[
          _Heading(icon: Iconsax.activity, title: 'To do around ${spot.name}'),
          Container(
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              color: scheme.surfaceContainer,
              borderRadius: AppRadii.mdAll,
              border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
            ),
            child: Row(
              children: [
                const IconDisc(Iconsax.magic_star, size: 34),
                const SizedBox(width: AppSpacing.md),
                const Expanded(child: Text('Ask Saarthi what is worth doing here', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600))),
                TextButton(
                  onPressed: () => AssistantScreen.ask(context, 'What are the best things to do around $where${city == null ? '' : ', $city'}?'),
                  child: const Text('Ask'),
                ),
              ],
            ),
          ),
        ],

        // Must-see.
        if (_must.isNotEmpty && pack != null) ...[
          _Heading(icon: Iconsax.star_1, title: 'Must see here'),
          SizedBox(
            height: 128,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              itemCount: _must.length,
              separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.sm),
              itemBuilder: (context, i) {
                final (p, km) = _must[i];
                return _MustTile(place: p, km: km, onTap: () => showPlaceSheet(context, pack: pack, place: p, km: km));
              },
            ),
          ),
        ],

        const SizedBox(height: AppSpacing.xl),
        Row(
          children: [
            Container(width: 3, height: 18, decoration: BoxDecoration(color: AppColors.primary, borderRadius: BorderRadius.circular(2))),
            const SizedBox(width: 8),
            const Text('Your whole trip', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          ],
        ),
      ],
    );
  }

  static String _partLabel(DayPart p) => switch (p) {
    DayPart.morning => 'This morning',
    DayPart.midday => 'This afternoon',
    DayPart.evening => 'This evening',
    DayPart.night => 'Tonight',
  };
}

class _Heading extends StatelessWidget {
  const _Heading({required this.icon, required this.title, this.note});

  final IconData icon;
  final String title;
  final String? note;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.xl, bottom: AppSpacing.sm),
    child: Row(
      children: [
        Icon(icon, size: 18, color: AppColors.primary),
        const SizedBox(width: 8),
        Expanded(
          child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        ),
        if (note != null) Text(note!, style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
      ],
    ),
  );
}

class _PlaceRow extends StatelessWidget {
  const _PlaceRow({required this.place, required this.km, required this.good, required this.onTap});

  final PackPlace place;
  final double km;
  final bool good;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Material(
        color: scheme.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.mdAll,
          side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Row(
              children: [
                IconDisc(placeIcon(place.category), size: 38),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(place.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
                      Text('${place.categoryLabel}  ·  ${kmLabel(km)}', style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                    ],
                  ),
                ),
                if (good)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: const Color(0xFF0E9F6E).withValues(alpha: 0.12), borderRadius: BorderRadius.circular(AppRadii.pill)),
                    child: const Text('Good now', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF0E9F6E))),
                  ),
                const SizedBox(width: 4),
                Icon(Iconsax.arrow_right_3, size: 16, color: AppColors.textHint),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MustTile extends StatelessWidget {
  const _MustTile({required this.place, required this.km, required this.onTap});

  final PackPlace place;
  final double km;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: 158,
      child: Material(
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
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                IconDisc(placeIcon(place.category), size: 36),
                const Spacer(),
                Text(place.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, height: 1.2)),
                const SizedBox(height: 2),
                Text('${place.categoryLabel}  ·  ${kmLabel(km)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: AppColors.textSecondary)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
