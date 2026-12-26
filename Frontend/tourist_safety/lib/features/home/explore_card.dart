import 'dart:async';

import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saarthi_core/saarthi_core.dart';

import '../../app/theme/tokens.dart';
import '../../app/tour/spots.dart';
import '../../app/tour/tour.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/place_picture.dart';
import '../../utils/app_colors.dart';
import '../ai/assistant/assistant_screen.dart';
import '../ai/rag/city_guides_service.dart';
import '../best_plans/plan_parts.dart' show PlansDoor;
import '../guide/city_pack.dart';
import '../guide/guide_sheets.dart' show CategoryBand, showPlaceSheet;
import '../me/tastes.dart';
import '../onboarding/travel_style.dart';
import '../me/me_state.dart';
import '../me/me_store.dart';
import '../trips/trip_api.dart';

/// The part of the day, which decides what is worth suggesting.
enum DayPart { morning, midday, evening, night }

DayPart dayPartOf(DateTime t) => switch (t.hour) {
  >= 5 && < 11 => DayPart.morning,
  >= 11 && < 16 => DayPart.midday,
  >= 16 && < 19 => DayPart.evening,
  _ => DayPart.night,
};

/// One idea for right now: a chip that asks Saarthi the question for the traveller.
@immutable
class ExploreIdea {
  const ExploreIdea(this.icon, this.label, this.question);

  final IconData icon;
  final String label;
  final String question;
}

/// Six ideas for every part of the day. Three show at a time, and which three changes as the
/// hours and days go by (two of the three are new each step), so Explore never looks the same twice.
List<ExploreIdea> _pool(DayPart part, String inCity) => switch (part) {
  DayPart.morning => [
    ExploreIdea(Iconsax.coffee, 'Breakfast', 'Where can I get a good local breakfast $inCity?'),
    ExploreIdea(Iconsax.tree, 'Morning walk', 'A nice place for a morning walk $inCity?'),
    const ExploreIdea(Iconsax.calendar_1, 'Plan my day', 'Plan my day here'),
    ExploreIdea(Iconsax.sun_1, 'Sunrise spot', 'Where is a good place to catch the morning light $inCity?'),
    ExploreIdea(Iconsax.shop, 'Fresh markets', 'Morning markets $inCity worth a look?'),
    ExploreIdea(Iconsax.building_3, 'Early temples', 'Quiet places to visit early $inCity before the crowds?'),
  ],
  DayPart.midday => [
    ExploreIdea(Iconsax.reserve, 'Lunch', 'Where should I have lunch $inCity? Local favourites please'),
    ExploreIdea(Iconsax.building_4, 'Indoors', 'Good indoor places to visit $inCity this afternoon?'),
    ExploreIdea(Iconsax.magic_star, 'Hidden gems', 'Hidden gems $inCity that most tourists miss?'),
    ExploreIdea(Iconsax.coffee, 'Cafe break', 'A calm cafe $inCity to rest in the heat of the day?'),
    ExploreIdea(Iconsax.bag_2, 'Local shopping', 'What is worth buying $inCity and where?'),
    ExploreIdea(Iconsax.camera, 'Photo spots', 'Best photo spots $inCity right now?'),
  ],
  DayPart.evening => [
    ExploreIdea(Iconsax.sun_fog, 'Sunset', 'Where can I watch the sunset $inCity today?'),
    ExploreIdea(Iconsax.shop, 'Markets', 'Evening markets or street food $inCity?'),
    ExploreIdea(Iconsax.magic_star, 'Tonight', "What's good to do $inCity this evening?"),
    ExploreIdea(Iconsax.tree, 'Evening stroll', 'A safe, lively place for an evening stroll $inCity?'),
    ExploreIdea(Iconsax.music, 'Culture show', 'Any music or cultural shows $inCity this evening?'),
    ExploreIdea(Iconsax.coffee, 'Tea and snacks', 'Where do locals go for evening tea and snacks $inCity?'),
  ],
  DayPart.night => [
    ExploreIdea(Iconsax.reserve, 'Dinner', 'Good places for dinner $inCity that are open now?'),
    const ExploreIdea(Iconsax.car, 'Ride back', 'How do I get back safely at this hour? Fares and options'),
    const ExploreIdea(Iconsax.calendar_1, 'Plan tomorrow', 'Plan tomorrow for me'),
    ExploreIdea(Iconsax.cake, 'Late dessert', 'Where can I get dessert or a late snack $inCity?'),
    ExploreIdea(Iconsax.moon, 'Night views', 'Is there a safe place with a night view $inCity?'),
    const ExploreIdea(Iconsax.shield_tick, 'Stay safe', 'What should I watch out for tonight here?'),
  ],
};

/// A number that moves on every few hours and every day: the rotation behind Explore.
int exploreSeed(DateTime t) => t.difference(DateTime(2024)).inDays * 3 + t.hour ~/ 8;

/// Three ideas that fit the hour, with the city's name when Saarthi knows it. Two of the three
/// differ from the previous [seed]. [late]: nobody serves dinner any more.
List<ExploreIdea> exploreIdeas(DayPart part, {String? city, int seed = 0, bool late = false}) {
  final inCity = city == null ? 'near me' : 'in $city';
  final pool = [
    for (final i in _pool(part, inCity))
      if (late && i.label == 'Dinner') ExploreIdea(i.icon, 'Food now', 'Where can I still get something to eat $inCity at this hour?') else i,
  ];
  final start = (seed * 2) % pool.length;
  return [for (var i = 0; i < 3; i++) pool[(start + i) % pool.length]];
}

/// Categories that are places to go (not hotels, stations or services).
const _visitable = {
  'viewpoint', 'museum', 'zoo', 'park', 'nature', 'heritage', 'religious', 'market', 'shopping', //
  'food', 'nightlife', 'activity', 'sight',
};

/// How well a category suits the part of the day: lower is better, added to the distance in km.
double _fit(String category, DayPart part) => switch ((part, category)) {
  (DayPart.morning, 'park' || 'nature' || 'viewpoint' || 'religious') => -1.5,
  (DayPart.midday, 'museum' || 'heritage' || 'zoo' || 'food' || 'shopping') => -1.5,
  (DayPart.evening, 'viewpoint' || 'market' || 'food' || 'park') => -1.5,
  (DayPart.night, 'food' || 'nightlife' || 'market') => -2,
  // Out in the dark or closed: forests, zoos, museums.
  (DayPart.night, 'nature' || 'park' || 'zoo' || 'museum' || 'viewpoint' || 'heritage') => 6,
  _ => 0,
};

/// Shut at this hour as a rule: a market at half past ten, a kitchen at two in the night.
bool _shut(String category, int hour) => switch (category) {
  'market' || 'shopping' || 'religious' => hour >= 21 || hour < 5,
  'food' => hour >= 23 || hour < 5,
  'nightlife' => hour >= 1 && hour < 17,
  _ => false,
};

/// True when the category is a natural pick for this part of the day ("Good now"), and open at [at].
bool goodNow(String category, DayPart part, {DateTime? at}) => _fit(category, part) < 0 && (at == null || !_shut(category, at.hour));

/// The places worth a look from ([lat], [lng]) now: near ones first, the ones that suit the hour
/// pulled forward, at most [limit], none farther than [maxKm].
List<(PackPlace, double)> pickExplorePlaces(
  CityPack pack,
  double lat,
  double lng,
  DayPart part, {
  int limit = 8,
  double maxKm = 30,
  Set<String> interests = const {},
  Tastes? tastes,
  DateTime? at,
}) {
  final liked = {for (final i in interests) ...?_interestCategories[i]};
  final scored = <(PackPlace, double, double)>[];
  for (final p in pack.places) {
    final (a, o) = (p.lat, p.lng);
    if (a == null || o == null || !_visitable.contains(p.category)) continue;
    final km = distanceKm(lat, lng, a, o);
    if (km > maxKm) continue;
    // What they like comes a little closer: as learned, else as they said it ("Make Saarthi yours").
    final suits = tastes != null && tastes.on ? 3 * suitsThem(tastes, p.serves, p.category).score : (liked.contains(p.category) ? 1.5 : 0);
    scored.add((p, km, km + (at != null && _shut(p.category, at.hour) ? 6 : _fit(p.category, part)) - suits));
  }
  scored.sort((x, y) => x.$3.compareTo(y.$3));
  return [for (final s in scored.take(limit)) (s.$1, s.$2)];
}

/// Interests from "Make Saarthi yours" and the guide categories they mean.
const _interestCategories = <String, List<String>>{
  'nature': ['park', 'nature', 'viewpoint', 'zoo', 'garden'],
  'heritage': ['heritage', 'museum', 'monument'],
  'temples and spiritual places': ['religious'],
  'food': ['food', 'cafe'],
  'shopping and markets': ['market', 'shopping'],
  'adventure': ['activity', 'trek'],
  'photography': ['viewpoint', 'heritage'],
  'nightlife': ['nightlife'],
};

String kmLabel(double km) => formatKm(km);

/// Home's "Explore": ideas for this hour (they ask Saarthi) and a rail of places nearby from the
/// offline city guide, the ones that suit the hour first. Ideas show everywhere; places only once
/// a guide for where the traveller is sits on the phone.
class ExploreCard extends StatefulWidget {
  const ExploreCard({super.key, this.clock, this.locate});

  /// Bumped by Home's pull-to-refresh.
  static final reload = ValueNotifier<int>(0);

  /// For tests: the time to plan for.
  final DateTime Function()? clock;

  /// For tests: the guide and the point to explore from, in place of the phone's.
  final Future<(CityPack, double, double)?> Function()? locate;

  static Future<(CityPack, double, double)?> _locate() async => await _ahead() ?? await _here();

  /// On a train or a bus to another town: what waits there, not what they are leaving.
  static Future<(CityPack, double, double)?> _ahead() async {
    final me = MeStore.instance.state.value, leg = me?.leg;
    if (me?.phase != MePhase.journey || leg?.state != 'on') return null;
    final to = (await TripApi.instance.kept())?.plan.items.where((i) => i.id == leg!.item).firstOrNull?.to;
    if (to == null || !to.placed) return null;
    final pack = await CityPacks.instance.near(to.lat!, to.lng!, withinKm: 25);
    return pack == null ? null : (pack, to.lat!, to.lng!);
  }

  static Future<(CityPack, double, double)?> _here() async {
    final at = await SaarthiCore.getLastEstimate();
    if (at == null) return null;
    final pack = await CityPacks.instance.near(at.lat, at.lon, withinKm: 25);
    return pack == null ? null : (pack, at.lat, at.lon);
  }

  @override
  State<ExploreCard> createState() => _ExploreCardState();
}

class _ExploreCardState extends State<ExploreCard> {
  CityPack? _pack;
  int _turns = 0;
  String? _riding;
  List<(PackPlace, double)> _places = const [];
  late DayPart _part = dayPartOf(_now());
  late int _seed = exploreSeed(_now());
  late final AppLifecycleListener _life;
  final _packs = CityGuidesService.instance.packsChanged;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    ExploreCard.reload.addListener(_turn);
    _packs.addListener(_load);
    TasteStore.instance.now.addListener(_load);
    MeStore.instance.state.addListener(_onMe);
    _life = AppLifecycleListener(onResume: _load);
    _load();
  }

  @override
  void dispose() {
    ExploreCard.reload.removeListener(_turn);
    _packs.removeListener(_load);
    TasteStore.instance.now.removeListener(_load);
    MeStore.instance.state.removeListener(_onMe);
    _life.dispose();
    super.dispose();
  }

  /// They got on or off: another town. Its own answer every few minutes changes nothing.
  void _onMe() {
    final me = MeStore.instance.state.value, on = me?.phase == MePhase.journey && me?.leg?.state == 'on' ? me!.leg!.item : null;
    if (on == _riding) return;
    _riding = on;
    _load();
  }

  /// Pull to refresh turns the page: fresh ideas, not the same ones again.
  void _turn() {
    _turns++;
    _load();
  }

  void _load() => unawaited(_find().catchError((Object e) => debugPrint('[explore] $e')));

  Future<void> _find() async {
    final part = dayPartOf(_now());
    final found = await (widget.locate ?? ExploreCard._locate)();
    if (!mounted) return;
    setState(() {
      _part = part;
      _seed = exploreSeed(_now()) + _turns;
      _pack = found?.$1;
      _places = found == null ? const [] : pickExplorePlaces(
              found.$1,
              found.$2,
              found.$3,
              part,
              interests: TravelStyle.interests,
              tastes: TasteStore.instance.now.value,
              at: _now(),
            );
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final pack = _pack;
    final ideas = exploreIdeas(_part, city: pack?.name, seed: _seed, late: _now().hour >= 23 || _now().hour < 5);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: AppSpacing.xl, bottom: AppSpacing.md),
          child: Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(Iconsax.discover, size: 16, color: scheme.primary),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  pack == null ? 'Explore' : 'Explore ${pack.name}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              Text(_riding == null ? _partLabel(_part) : 'When you arrive', style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant)),
            ],
          ),
        ),
        // Ideas for now: each asks Saarthi, so they work with or without a guide on the phone.
        Row(
          children: [
            for (final (i, idea) in ideas.indexed) ...[
              if (i > 0) const SizedBox(width: AppSpacing.sm),
              Expanded(child: _IdeaTile(idea: idea)),
            ],
          ],
        ),
        AnimatedSize(
          duration: AppMotion.medium,
          curve: AppMotion.standard,
          alignment: Alignment.topCenter,
          child: pack == null || _places.isEmpty
              ? const SizedBox(width: double.infinity)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // At night most of them are shut: said once, before somebody sets out for a temple at three.
                    if (_part == DayPart.night && _riding == null && !goodNow(_places.first.$1.category, _part, at: _now()))
                      Padding(
                        padding: const EdgeInsets.only(top: AppSpacing.md, left: AppSpacing.xs),
                        child: Text(
                          _now().hour < 5 ? 'For the morning' : 'For tomorrow',
                          style: theme.textTheme.labelLarge?.copyWith(color: scheme.onSurfaceVariant, fontWeight: FontWeight.w600),
                        ),
                      ),
                    const SizedBox(height: AppSpacing.md),
                    SizedBox(
                      height: 178,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        clipBehavior: Clip.none,
                        itemCount: _places.length,
                        separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.sm),
                        itemBuilder: (context, i) {
                          final (place, km) = _places[i];
                          return TourSpot(
                            Spots.explore,
                            key: ValueKey(place.id),
                            ready: i == 0,
                            child: _PlaceTile(
                              place: place,
                              km: km,
                              now: goodNow(place.category, _part, at: _now()),
                              why: suitsThem(TasteStore.instance.now.value, place.serves, place.category).why,
                              // The best fit leads, larger than the rest: a rail of equals reads flat.
                              featured: i == 0 && _places.length > 2,
                              onOpen: () => showPlaceSheet(context, pack: pack, place: place, km: km),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
        ),
        PlansDoor(cityId: pack?.id, city: pack?.name),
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

class _IdeaTile extends StatelessWidget {
  const _IdeaTile({required this.idea});

  final ExploreIdea idea;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: '${idea.label}. Ask Saarthi.',
      excludeSemantics: true,
      child: Material(
        color: scheme.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.mdAll,
          side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => AssistantScreen.ask(context, idea.question),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.md, horizontal: AppSpacing.xs),
            child: Column(
              children: [
                IconDisc(idea.icon, size: 36),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  idea.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PlaceTile extends StatelessWidget {
  const _PlaceTile({
    required this.place,
    required this.km,
    required this.now,
    required this.onOpen,
    this.featured = false,
    this.why,
  });

  final bool featured;

  /// "You like viewpoints", when that is why it stands here.
  final String? why;

  final PackPlace place;
  final double km;
  final bool now;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: '${place.name}, ${place.categoryLabel}, ${kmLabel(km)} away${now ? ', good now' : ''}${why == null ? '' : ', $why'}',
      excludeSemantics: true,
      child: SizedBox(
        width: featured ? 236 : 166,
        child: Material(
          color: scheme.surfaceContainer,
          shape: RoundedRectangleBorder(
            borderRadius: AppRadii.lgAll,
            side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onOpen,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height: 106,
                  width: double.infinity,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      PlacePicture(place.photos, free: place.picture, meanwhile: CategoryBand(place.category)),
                      if (now)
                        Positioned(
                          top: AppSpacing.sm,
                          left: AppSpacing.sm,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                            decoration: BoxDecoration(color: scheme.surface, borderRadius: AppRadii.smAll),
                            child: Text(
                              'Good now',
                              style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: AppColors.successText),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.md, AppSpacing.sm),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          place.name,
                          maxLines: why == null ? 2 : 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, height: 1.2),
                        ),
                        const Spacer(),
                        if (why case final w?)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 2),
                            child: Row(
                              children: [
                                Icon(Iconsax.heart, size: 12, color: AppColors.primary),
                                const SizedBox(width: 3),
                                Flexible(
                                  child: Text(
                                    w,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        Row(
                          children: [
                            Icon(Iconsax.location, size: 12, color: AppColors.textSecondary),
                            const SizedBox(width: 3),
                            Flexible(
                              child: Text(
                                '${kmLabel(km)} · ${place.categoryLabel}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
