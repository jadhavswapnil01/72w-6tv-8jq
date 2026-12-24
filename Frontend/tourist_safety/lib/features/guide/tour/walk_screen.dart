import 'dart:async';

import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:go_router/go_router.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/routes.dart';
import '../../../app/theme/tokens.dart';
import '../../../core/location/geo.dart';
import '../../../core/location/location_service.dart';
import '../../../core/ui/glance.dart';
import '../../../core/ui/motion.dart';
import '../../../core/ui/place_picture.dart';
import '../../../core/ui/presentation.dart';
import '../../../utils/app_colors.dart';
import '../../../widgets/app_feedback.dart';
import '../../../widgets/app_page.dart';
import '../../map/shown_route.dart';
import '../../map/way_on_map.dart';
import '../../map/zone_sheet.dart' show zoneColor;
import '../../map/zones_v2.dart';
import '../../near/near.dart' show metresText;
import '../city_pack.dart';
import '../guide_sheets.dart';
import 'guide_walk.dart';
import 'tour.dart';
import 'tour_follow.dart';
import 'tour_parts.dart';
import 'tour_screen.dart' show TourArgs;

/// A walk past some sights of a town: before the start how long it is and what to bring, then a story at each stop, which begins by
/// itself when the traveller is there.
class WalkScreen extends StatefulWidget {
  const WalkScreen({super.key, required this.cityId, required this.walkId, this.pack});

  final int cityId, walkId;

  /// The guide it was opened from; read from the phone otherwise.
  final CityPack? pack;

  @override
  State<WalkScreen> createState() => _WalkScreenState();
}

class _WalkScreenState extends State<WalkScreen> {
  late final Future<CityPack?> _pack = widget.pack == null ? CityPacks.instance.load(widget.cityId) : SynchronousFuture(widget.pack);
  final _keys = <int, GlobalKey>{};
  int? _shown;

  @override
  void initState() {
    super.initState();
    GuideWalk.instance.addListener(_follow);
  }

  @override
  void dispose() {
    final walk = GuideWalk.instance..removeListener(_follow);
    // One after the other is for this page; with the traveller it goes on in the pocket.
    if (walk.isOf('w${widget.cityId}-${widget.walkId}') && !walk.follows) walk.end();
    super.dispose();
  }

  /// The stop that is told comes into view.
  void _follow() {
    final at = GuideWalk.instance.telling?.id;
    if (at == _shown) return;
    _shown = at;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_keys[at]?.currentContext case final c? when mounted) {
        unawaited(Scrollable.ensureVisible(c, duration: MediaQuery.disableAnimationsOf(c) ? Duration.zero : AppMotion.long, alignment: 0.15));
      }
    });
  }

  Future<void> _start(TourPlan plan, {required bool follow}) async {
    if (follow && !await mayFollow()) {
      if (mounted) AppFeedback.show(context, 'Without Location the stories cannot follow you. You can listen in order.');
      return;
    }
    final f = LocationService.instance.lastFix.value;
    GuideWalk.instance.start(follow && f != null ? plan.from(f.lat, f.lon) : plan, follow: follow);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<CityPack?>(
    future: _pack,
    builder: (context, snap) {
      final pack = snap.data;
      final walk = pack?.walks.where((w) => w.id == widget.walkId).firstOrNull;
      final plan = pack == null || walk == null ? null : TourPlan.ofWalk(pack, walk);
      return AppPage(
        title: 'Walk',
        fallbackRoute: Routes.cityGuide(widget.cityId),
        bodyBuilder: (context, inset) {
          if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
          if (pack == null || walk == null || plan == null) {
            return ListView(
              padding: inset,
              children: const [
                SizedBox(height: AppSpacing.xxl),
                Center(child: IconDisc(Icons.directions_walk_rounded, size: 64)),
                SizedBox(height: AppSpacing.lg),
                Text('This walk is not in the guide any more. The guide was written again; it may hold another one.', textAlign: TextAlign.center),
              ],
            );
          }
          return _body(context, pack, walk, plan, inset);
        },
      );
    },
  );

  Widget _body(BuildContext context, CityPack pack, PackWalk walk, TourPlan written, EdgeInsets inset) => Stack(
    children: [
      ListenableBuilder(
        listenable: Listenable.merge([Tours.instance.heard(written.key), _Telling.of(GuideWalk.instance)]),
        builder: (context, _) {
          final on = GuideWalk.instance.isOf(written.key);
          final plan = on ? GuideWalk.instance.plan! : written;
          final heard = Tours.instance.heard(written.key).value;
          final n = plan.stops.where((s) => heard.contains(s.id)).length;
          final places = {for (final p in pack.places) p.id: p};
          return ListView(
            padding: inset.copyWith(bottom: inset.bottom + 150),
            children: [
              _Start(
                pack: pack,
                walk: walk,
                plan: plan,
                places: places,
                on: on,
                onStart: (follow) => _start(written, follow: follow),
              ),
              TourHeading('The stops', Iconsax.routing_2, trailing: n == 0 ? null : '$n of ${plan.stops.length} heard'),
              if (n > 0) ...[TourProgress(seen: n, total: plan.stops.length), const SizedBox(height: AppSpacing.md)],
              for (final (i, s) in plan.stops.indexed)
                StopRail(
                  key: _keys.putIfAbsent(s.id, GlobalKey.new),
                  n: i + 1,
                  last: i == plan.stops.length - 1,
                  seen: heard.contains(s.id),
                  current: on && GuideWalk.instance.telling?.id == s.id,
                  gap: i == plan.stops.length - 1 ? null : _between(s, plan.stops[i + 1]),
                  child: _WalkStop(
                    pack: pack,
                    place: places[s.id]!,
                    speaking: on && GuideWalk.instance.playing && GuideWalk.instance.telling?.id == s.id,
                    onListen: () {
                      final g = GuideWalk.instance;
                      if (!on) return g.start(written, follow: false, at: s.id);
                      g.telling?.id == s.id ? g.toggle() : g.tell(s.id);
                    },
                  ),
                ),
            ],
          );
        },
      ),
      Positioned(
        left: AppSpacing.md,
        right: AppSpacing.md,
        bottom: MediaQuery.paddingOf(context).bottom + AppSpacing.md,
        child: StoryBar(
          plan: written,
          label: 'STORIES',
          onStart: () => unawaited(_start(written, follow: _near(written))),
        ),
      ),
    ],
  );

  static String _between(TalkStop a, TalkStop b) => '${metresText(distanceM(a.lat!, a.lng!, b.lat!, b.lng!) * 1.3)} on foot';
}

/// Whether the walk can begin where they are; not knowing counts as yes.
bool _near(TourPlan p) {
  final f = LocationService.instance.lastFix.value;
  final m = f == null ? null : p.metresFrom(f.lat, f.lon);
  return m == null || m < 1500;
}

/// Tells of the walk only when what is told changes, not at every quarter of a second.
class _Telling extends ChangeNotifier {
  _Telling(this._walk);

  static _Telling? _one;
  static _Telling of(GuideWalk w) => _one ??= _Telling(w);

  final GuideWalk _walk;
  Object? _was;

  Object _now() => (_walk.plan, _walk.telling?.id, _walk.playing, _walk.over);

  void _look() {
    final now = _now();
    if (now == _was) return;
    _was = now;
    notifyListeners();
  }

  @override
  void addListener(VoidCallback listener) {
    if (!hasListeners) {
      _was = _now();
      _walk.addListener(_look);
    }
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!hasListeners) _walk.removeListener(_look);
  }
}

/// Everything one wants to know before the first step.
class _Start extends StatelessWidget {
  const _Start({required this.pack, required this.walk, required this.plan, required this.places, required this.on, required this.onStart});

  final CityPack pack;
  final PackWalk walk;
  final TourPlan plan;
  final Map<int, PackPlace> places;
  final bool on;
  final void Function(bool follow) onStart;

  @override
  Widget build(BuildContext context) {
    final f = LocationService.instance.lastFix.value;
    final away = f == null ? null : plan.metresFrom(f.lat, f.lon);
    final near = _near(plan);
    final now = DateTime.now();
    final risks = [
      for (final z in ZonesV2Store.instance.zones)
        if (z.levelAt(now) case final l?)
          for (final s in plan.stops)
            if (z.contains(s.lat!, s.lng!)) (zone: z, level: l, stop: s.title),
    ];
    final follow = FilledButton.icon(
      onPressed: () => onStart(true),
      icon: const Icon(Icons.directions_walk_rounded, size: 19),
      label: const Text('Start walk'),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Pictures([for (final s in plan.stops) places[s.id]!]),
        const SizedBox(height: AppSpacing.md),
        Text(
          plan.title,
          style: TextStyle(fontSize: 22, height: 1.2, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
        ),
        Text(
          ['Walk in ${pack.name}', if (away != null) away < 100 ? 'you are here' : '${metresText(away)} from you'].join('  ·  '),
          style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
        ),
        const SizedBox(height: AppSpacing.md),
        GlanceGrid([
          Glance(Iconsax.timer_1, 'Time', 'From ${longText(walk.minutes + plan.minutes)}'),
          Glance(Icons.directions_walk_rounded, 'On foot', metresText(walk.metres)),
          Glance(Iconsax.routing_2, 'Stops', '${plan.stops.length}'),
          Glance(Iconsax.headphone, 'Stories', longText(plan.minutes)),
        ]),
        SwapFade(
          child: on
              ? const SizedBox(width: double.infinity)
              : Column(
                  key: const ValueKey('before'),
                  children: [
                    const SizedBox(height: AppSpacing.md),
                    const PointLine(icon: Iconsax.headphone, text: 'Bring headphones. Keep one ear free near traffic.', maxLines: 4),
                    const PointLine(
                      icon: Iconsax.location,
                      text: 'Each story begins by itself when you reach its stop, with the phone in your pocket.',
                      maxLines: 4,
                    ),
                    const PointLine(icon: Iconsax.document_download, text: 'Works without internet.'),
                    for (final r in risks.take(2))
                      PointLine(
                        icon: Iconsax.danger,
                        color: zoneColor(r.level),
                        text: '${r.stop}: ${r.zone.title}. ${r.level.label} now.',
                        maxLines: 4,
                      ),
                    const SizedBox(height: AppSpacing.xs),
                    if (near) ...[
                      SizedBox(width: double.infinity, child: follow),
                      TextButton.icon(
                        onPressed: () => onStart(false),
                        icon: const Icon(Iconsax.headphone, size: 17),
                        label: const Text('Listen in order, wherever you are'),
                      ),
                    ] else ...[
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: () => onStart(false),
                          icon: const Icon(Iconsax.headphone, size: 18),
                          label: const Text('Listen in order'),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () => onStart(true),
                        icon: const Icon(Icons.directions_walk_rounded, size: 18),
                        label: const Text('Start walk, I am on my way there'),
                      ),
                    ],
                  ],
                ),
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: DetailsLink(
            label: 'Show on map',
            icon: Iconsax.map_1,
            onTap: () => WayOnMap.route(
              context,
              ShownRoute.day(plan.title, [
                for (final s in plan.stops)
                  RouteStop(LatLng(s.lat!, s.lng!), s.title, googleId: places[s.id]?.googlePlaceId, picture: places[s.id]?.picture),
              ]),
            ),
          ),
        ),
      ],
    );
  }
}

/// Three of its sights: one large, two beside it.
class _Pictures extends StatelessWidget {
  const _Pictures(this.places);

  final List<PackPlace> places;

  @override
  Widget build(BuildContext context) {
    final shown = [...places.where((p) => p.picture != null), ...places.where((p) => p.picture == null)].take(3).toList();
    if (shown.first.picture == null)
      return ClipRRect(
        borderRadius: AppRadii.lgAll,
        child: SizedBox(height: 96, child: CategoryBand(shown.first.category)),
      );
    Widget pic(PackPlace p) => PlacePicture(p.photos, free: p.picture, google: false, meanwhile: CategoryBand(p.category));
    final beside = shown.skip(1).where((p) => p.picture != null).toList();
    return ClipRRect(
      borderRadius: AppRadii.lgAll,
      child: SizedBox(
        height: 190,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(flex: 2, child: pic(shown.first)),
            if (beside.isNotEmpty) ...[
              const SizedBox(width: 3),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (i, p) in beside.indexed) ...[if (i > 0) const SizedBox(height: 3), Expanded(child: pic(p))],
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _WalkStop extends StatelessWidget {
  const _WalkStop({required this.pack, required this.place, required this.speaking, required this.onListen});

  final CityPack pack;
  final PackPlace place;
  final bool speaking;
  final VoidCallback onListen;

  @override
  Widget build(BuildContext context) {
    final small = TextButton.styleFrom(
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.md, AppSpacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SightThumb(place.picture, size: 52, large: place.photos, sign: IconDisc(placeIcon(place.category), size: 52, iconSize: 24)),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      place.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 15, height: 1.25, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                    ),
                    Text(place.categoryLabel, style: TextStyle(fontSize: 12, height: 1.4, color: AppColors.textSecondary)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          InlineExpand(
            text: place.about!,
            collapsedLines: 2,
            style: TextStyle(fontSize: 13.5, height: 1.45, color: AppColors.textSecondary),
          ),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TextButton.icon(
                style: small,
                onPressed: onListen,
                icon: Icon(speaking ? Iconsax.pause : Iconsax.volume_high, size: 16),
                label: Text(speaking ? 'Pause' : 'Listen'),
              ),
              TextButton.icon(
                style: small,
                onPressed: () => unawaited(showPlaceSheet(context, pack: pack, place: place)),
                icon: const Icon(Iconsax.info_circle, size: 16),
                label: const Text('Details'),
              ),
              if (place.tour != null)
                TextButton.icon(
                  style: small,
                  onPressed: () => context.push(Routes.tour(place.id), extra: (place: place, city: pack.name, cityId: pack.id) as TourArgs),
                  icon: const Icon(Iconsax.routing_2, size: 16),
                  label: const Text('Tour inside'),
                ),
              if (place.from case final f?) SourceLink(f, short: true),
            ],
          ),
        ],
      ),
    );
  }
}
