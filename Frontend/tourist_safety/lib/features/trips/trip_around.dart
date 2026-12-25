// lib/features/trips/trip_around.dart
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/motion.dart';
import '../../core/ui/place_picture.dart';
import '../../utils/app_colors.dart';
import '../guide/city_pack.dart';
import '../guide/guide_sheets.dart' show CategoryBand, showPlaceSheet;
import '../home/explore_card.dart' show DayPart, dayPartOf, goodNow, kmLabel, pickExplorePlaces;
import '../me/tastes.dart';
import '../onboarding/travel_style.dart';
import 'day_line.dart';
import 'trip_plan.dart';

/// What is worth seeing around a stop, as pictures: first what fits this hour, then what nobody should miss. From the guide on the
/// phone, so it is there without internet too; nothing at all while the phone has no guide of the place.
class TripAround extends StatefulWidget {
  const TripAround({super.key, required this.spot, required this.items, required this.now, this.title});

  final TripSpot? spot;

  /// What is on the plan already is not offered again.
  final List<TripItem> items;
  final DateTime now;
  final String? title;

  @override
  State<TripAround> createState() => _TripAroundState();
}

class _TripAroundState extends State<TripAround> {
  CityPack? _pack;
  List<(PackPlace, double)> _places = const [];
  String? _for;

  static const _sights = {'heritage', 'viewpoint', 'sight', 'museum', 'nature', 'religious', 'park'};

  @override
  void initState() {
    super.initState();
    unawaited(_find());
  }

  @override
  void didUpdateWidget(TripAround old) {
    super.didUpdateWidget(old);
    unawaited(_find());
  }

  Future<void> _find() async {
    final spot = widget.spot, part = dayPartOf(widget.now), key = '${spot?.lat} ${spot?.lng} ${spot?.city} ${widget.now.hour} ${widget.items.length}';
    if (key == _for) return;
    _for = key;
    CityPack? pack;
    if (spot != null) {
      if (spot.placed) pack = await CityPacks.instance.near(spot.lat!, spot.lng!, withinKm: 25);
      if (pack == null && spot.city != null) pack = await CityPacks.instance.named(spot.city!);
    }
    if (!mounted || key != _for) return;
    final lat = spot?.lat ?? pack?.lat, lng = spot?.lng ?? pack?.lng;
    var places = const <(PackPlace, double)>[];
    if (pack != null && lat != null && lng != null) {
      final ids = {for (final i in widget.items) ?i.place?.placeId}, names = {for (final i in widget.items) i.label.toLowerCase()};
      bool fresh((PackPlace, double) p) => !ids.contains(p.$1.id) && !names.contains(p.$1.name.toLowerCase());
      final around = pickExplorePlaces(pack, lat, lng, part, limit: 12, maxKm: 12, interests: TravelStyle.interests, tastes: TasteStore.instance.now.value, at: widget.now).where(fresh).take(4).toList();
      // What must be seen there, whatever the hour.
      final seen = {for (final p in around) p.$1.id};
      final must = pickExplorePlaces(pack, lat, lng, DayPart.midday, limit: 30, maxKm: 40)
          .where((p) => _sights.contains(p.$1.category) && !seen.contains(p.$1.id) && fresh(p))
          .take(5);
      places = [...around, ...must];
    }
    setState(() {
      _pack = pack;
      _places = places;
    });
  }

  @override
  Widget build(BuildContext context) {
    final pack = _pack, spot = widget.spot;
    if (pack == null || _places.isEmpty) return const SizedBox.shrink();
    final part = dayPartOf(widget.now);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PartTitle(widget.title ?? 'Around ${spot?.name.isNotEmpty ?? false ? spot!.name : pack.name}'),
        SizedBox(
          height: 108 + 50 * MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0),
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            itemCount: _places.length,
            separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.sm),
            itemBuilder: (context, i) {
              final (p, km) = _places[i];
              return _Tile(place: p, km: km, good: goodNow(p.category, part, at: widget.now), onTap: () => showPlaceSheet(context, pack: pack, place: p, km: km));
            },
          ),
        ),
      ],
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({required this.place, required this.km, required this.good, required this.onTap});

  final PackPlace place;
  final double km;
  final bool good;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 158,
    child: PressScale(
      child: TripCard(
        child: InkWell(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    PlacePicture(place.photos, free: place.picture, meanwhile: CategoryBand(place.category)),
                    if (good)
                      Positioned(
                        left: AppSpacing.sm,
                        top: AppSpacing.sm,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.62), borderRadius: AppRadii.pillAll),
                          child: const Text('Good now', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white)),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.md, AppSpacing.sm),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      place.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13.5, height: 1.25, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                    ),
                    Text(
                      '${place.categoryLabel}  ·  ${kmLabel(km)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, height: 1.35, color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
