import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../app/tour/spots.dart';
import '../../app/tour/tour.dart' show TourSpot;
import '../../core/ui/glance.dart';
import '../../core/ui/place_picture.dart';
import '../../core/ui/presentation.dart';
import '../../utils/app_colors.dart';
import '../../widgets/app_feedback.dart';
import '../map/way_on_map.dart';
import '../trips/add_place_card.dart';
import '../trips/trip_api.dart';
import '../trips/trip_plan.dart';
import 'city_pack.dart';
import 'tour/tour.dart' show Tour, tourKinds;

IconData placeIcon(String category) => switch (category) {
  'viewpoint' => Icons.landscape_outlined,
  'museum' => Icons.museum_outlined,
  'zoo' => Icons.pets_outlined,
  'park' => Icons.park_outlined,
  'nature' => Icons.forest_outlined,
  'heritage' => Icons.account_balance_outlined,
  'religious' => Icons.temple_hindu_outlined,
  'market' || 'shopping' => Icons.storefront_outlined,
  'food' => Icons.restaurant_outlined,
  'nightlife' => Icons.local_cafe_outlined,
  'activity' => Icons.attractions_outlined,
  'transport' => Icons.directions_bus_outlined,
  'accommodation' => Icons.hotel_outlined,
  'hospital' => Icons.local_hospital_outlined,
  'clinic' => Icons.medical_services_outlined,
  'police' => Icons.local_police_outlined,
  'pharmacy' => Icons.local_pharmacy_outlined,
  'atm' => Icons.local_atm_outlined,
  'toilets' => Icons.wc,
  'fuel' => Icons.local_gas_station_outlined,
  'information' => Icons.info_outline,
  _ => Icons.place_outlined,
};

/// Where a photo of a place could be: its kind in a soft colour.
class CategoryBand extends StatelessWidget {
  const CategoryBand(this.category, {super.key, this.icon, this.size = 32});

  final String category;

  /// Instead of the sign of its kind.
  final IconData? icon;

  /// Of the sign.
  final double size;

  static Color _color(String c) => switch (c) {
    'park' || 'nature' || 'viewpoint' || 'zoo' => AppColors.success,
    'heritage' || 'museum' || 'religious' => AppColors.warning,
    'food' || 'market' || 'shopping' || 'nightlife' => const Color(0xFFF97316),
    _ => AppColors.info,
  };

  @override
  Widget build(BuildContext context) {
    final color = _color(category);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [color.withValues(alpha: 0.28), color.withValues(alpha: 0.08)],
        ),
      ),
      child: Center(child: Icon(icon ?? placeIcon(category), color: color, size: size)),
    );
  }
}

/// A place of the guide in a row: its picture, or the sign of its kind.
class PlaceThumb extends StatelessWidget {
  const PlaceThumb(this.place, {super.key, this.size = 44});

  final PackPlace place;
  final double size;

  @override
  Widget build(BuildContext context) => SightThumb(
    place.picture,
    size: size,
    sign: IconDisc(placeIcon(place.category), size: size, iconSize: size * 0.48),
  );
}

Future<void> callNumber(BuildContext context, String name, String dial) async {
  final yes = await AppDialog.confirm(
    context,
    title: 'Call $name?',
    message: 'Your phone opens the dialer with $dial.',
    confirmLabel: 'Call',
    icon: Iconsax.call,
  );
  if (yes) await launchUrl(Uri(scheme: 'tel', path: dial));
}

Future<void> _openCite(BuildContext context, PackCite c) async {
  final raw = c.url;
  if (raw == null) return;
  var uri = Uri.tryParse(raw);
  if (uri == null) return;
  // A tip from a video opens at the moment it is said.
  if (c.at != null && (uri.host.contains('youtube.') || uri.host == 'youtu.be')) {
    uri = uri.replace(queryParameters: {...uri.queryParameters, 't': '${c.at}s'});
  }
  final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) AppFeedback.error(context, 'Could not open the source.');
}

/// Opens [url] in the browser of the phone.
Future<void> openPage(BuildContext context, String url) async {
  final uri = Uri.tryParse(url);
  final ok = uri != null && uri.hasScheme && await launchUrl(uri, mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) AppFeedback.error(context, 'Could not open the page.');
}

/// Whose words stand above it, a tap from the page they were taken from. [short]: beside other buttons.
class SourceLink extends StatelessWidget {
  const SourceLink(this.from, {super.key, this.short = false});

  final GuideSource from;
  final bool short;

  @override
  Widget build(BuildContext context) => TextButton.icon(
    style: TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
      visualDensity: VisualDensity.compact,
      foregroundColor: AppColors.textSecondary,
    ),
    onPressed: () => unawaited(openPage(context, from.url)),
    icon: const Icon(Iconsax.document_text, size: 15),
    label: Text(
      short ? from.label : ['From ${from.label}', ?from.licence].join(', '),
      maxLines: short ? 1 : 2,
      overflow: TextOverflow.ellipsis,
    ),
  );
}

/// A place's card: what it is, tickets and timings, tips and warnings, what the sources say, and
/// the way there.
Future<void> showPlaceSheet(
  BuildContext context, {
  required CityPack pack,
  required PackPlace place,
  double? km,
  bool fromCentre = false,
}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (_) => DraggableScrollableSheet(
    expand: false,
    initialChildSize: 0.72,
    minChildSize: 0.4,
    maxChildSize: 0.95,
    builder: (context, scroll) => _PlaceSheet(
      pack: pack,
      place: place,
      km: km,
      fromCentre: fromCentre,
      scroll: scroll,
    ),
  ),
);

class _PlaceSheet extends StatefulWidget {
  const _PlaceSheet({
    required this.pack,
    required this.place,
    required this.scroll,
    this.km,
    this.fromCentre = false,
  });

  final CityPack pack;
  final PackPlace place;
  final ScrollController scroll;
  final double? km;
  final bool fromCentre;

  @override
  State<_PlaceSheet> createState() => _PlaceSheetState();
}

class _PlaceSheetState extends State<_PlaceSheet> {
  bool _adding = false;
  TripItem? _there;

  TripSpot get _spot {
    final p = widget.place, c = widget.pack;
    return TripSpot(name: p.name, city: c.name, lat: p.lat, lng: p.lng, placeId: p.id, cityId: c.id, gplace: p.googlePlaceId, category: p.category);
  }

  @override
  void initState() {
    super.initState();
    TripApi.instance.changed.addListener(_look);
    unawaited(_look());
  }

  @override
  void dispose() {
    TripApi.instance.changed.removeListener(_look);
    super.dispose();
  }

  /// Whether it is on the trip: also after Undo.
  Future<void> _look() async {
    final plan = (await TripApi.instance.kept())?.plan;
    if (mounted) setState(() => _there = plan == null ? null : onTrip(plan, _spot));
  }

  Future<void> _addToTrip() async {
    if (_adding) return;
    setState(() => _adding = true);
    final it = await addPlaceToTrip(context, _spot);
    if (!mounted) return;
    setState(() {
      _adding = false;
      _there = it ?? _there;
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.place;
    final scheme = Theme.of(context).colorScheme;
    final facts = widget.pack.factsAbout(p.id);
    final hours = p.field('hours') ?? p.hours;
    String? short(String? v) => v == null ? null : cleanGuideText(v);
    // Listings copied from travel guides ("X; hours: ...; price: ...") give tiles, not a highlight.
    final listing = <String, String>{};
    final rawHighlights = <String>[];
    for (final h in p.list('highlights')) {
      final parts = listingParts(h);
      if (parts.containsKey('hours') || parts.containsKey('price')) {
        listing.addAll(parts);
      } else {
        rawHighlights.add(h);
      }
    }
    final tickets = short(p.field('tickets')) ?? short(listing['price']);
    final open = short(hours) ?? short(listing['hours']);
    final glance = <Glance>[
      if (tickets case final v?) Glance(Iconsax.ticket, 'Tickets', v, wide: v.length > 26),
      if (open case final v?) Glance(Iconsax.clock, 'Open', v, wide: v.length > 26),
      if (short(p.field('time_needed')) case final v?) Glance(Iconsax.timer_1, 'Time needed', v),
      if (short(p.field('best_time')) case final v?) Glance(Iconsax.sun_1, 'Best time', v, wide: v.length > 26),
    ];
    final reach = short(p.field('how_to_reach'));
    final highlights = rawHighlights.map(cleanGuideText).where((h) => h.isNotEmpty).toList();
    final tips = p.list('tips');
    final warnings = p.list('warnings');
    final notes = [for (final w in warnings) (w, true), for (final t in tips) (t, false)];
    final km = widget.km;
    final about = p.about;

    return ListView(
      controller: widget.scroll,
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.xl),
      children: [
        PlaceGallery(p.photos, free: p.picture, meanwhile: CategoryBand(p.category)),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _IconBadge(icon: placeIcon(p.category), size: 44),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    p.name,
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, height: 1.2),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      p.categoryLabel,
                      if (km != null) '${formatKm(km)} ${widget.fromCentre ? 'from the centre' : 'away'}',
                    ].join('  ·  '),
                    style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (highlights.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.md),
          // Short highlights read best as chips; sentences as starred points.
          if (highlights.every((h) => h.length <= 36))
            Wrap(
              spacing: AppSpacing.xs + 2,
              runSpacing: AppSpacing.xs + 2,
              children: [
                for (final h in highlights.take(6))
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.08),
                      borderRadius: AppRadii.pillAll,
                    ),
                    child: Text(
                      h,
                      style: TextStyle(fontSize: 12.5, color: AppColors.textPrimary),
                    ),
                  ),
              ],
            )
          else
            for (final h in highlights.take(3)) PointLine(icon: Iconsax.star_1, text: h),
        ],
        if (glance.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.md),
          GlanceGrid(glance),
        ],
        if (tourKinds.contains(p.category)) ...[
          const SizedBox(height: AppSpacing.md),
          _TourBanner(place: p, pack: widget.pack),
        ],
        const SizedBox(height: AppSpacing.lg),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: () => WayOnMap.show(context, p.name, lat: p.lat, lng: p.lng, googleId: p.googlePlaceId),
                icon: const Icon(Iconsax.routing_2, size: 18),
                label: const Text('Directions'),
              ),
            ),
            if (p.lat != null && p.lng != null) ...[
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _there != null ? null : _addToTrip,
                  icon: _adding
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(_there != null ? Iconsax.tick_circle : Iconsax.add_circle, size: 18),
                  label: Text(
                    switch (_there) {
                      null => 'Add to trip',
                      final it => switch (tripDay(it.start)) {
                        final d? => dayText(d),
                        _ => 'On your trip',
                      },
                    },
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    semanticsLabel: _there == null ? null : onTripWords(_there!),
                  ),
                ),
              ),
            ],
          ],
        ),
        if (about != null) ...[
          const SizedBox(height: AppSpacing.lg),
          const _SheetHeading('About'),
          InlineExpand(
            text: about,
            style: TextStyle(fontSize: 14, height: 1.5, color: AppColors.textPrimary),
          ),
          if (p.from != null || p.official != null)
            Wrap(
              children: [
                if (p.from case final from?) SourceLink(from),
                if (p.official case final page?)
                  DetailsLink(
                    label: 'Official page',
                    icon: Iconsax.global,
                    onTap: () => unawaited(openPage(context, page)),
                  ),
              ],
            ),
        ],
        if (reach != null) ...[
          const SizedBox(height: AppSpacing.md),
          PointLine(icon: Iconsax.bus, text: reach, maxLines: 3),
        ],
        // Warnings first: they matter more than tips. Two show; the rest are a tap away.
        for (final (text, warning) in notes.take(2)) _Note(text, warning: warning),
        if (notes.length > 2)
          Align(
            alignment: Alignment.centerLeft,
            child: DetailsLink(
              label: '${notes.length - 2} more ${warnings.length > 2 ? 'tips and warnings' : 'tips'}',
              onTap: () => unawaited(
                showQuickCard<void>(
                  context,
                  builder: (_) => Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Tips for ${p.name}',
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                      ),
                      for (final (text, warning) in notes) _Note(text, warning: warning),
                    ],
                  ),
                ),
              ),
            ),
          ),
        if (facts.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.md),
          Divider(height: 1, color: scheme.outlineVariant.withValues(alpha: 0.5)),
          Align(
            alignment: Alignment.centerLeft,
            child: DetailsLink(
              label: 'What the sources say (${facts.length})',
              icon: Iconsax.document_text,
              onTap: () => showFactsSheet(context, title: p.name, facts: facts),
            ),
          ),
        ],
      ],
    );
  }
}

/// Saarthi as a guide here: the tour, stop by stop and read aloud.
class _TourBanner extends StatelessWidget {
  const _TourBanner({required this.place, required this.pack});

  final PackPlace place;
  final CityPack pack;

  @override
  Widget build(BuildContext context) {
    final tour = Tour.fromJson(place.tour);
    final line = tour == null
        ? 'Saarthi shows you around, stop by stop'
        : '${tour.stops.length} stops${tour.timeNeeded == null ? '' : ', ${tour.timeNeeded}'}, works offline';
    return TourSpot(
      Spots.placeTour,
      child: Material(
        color: AppColors.primary.withValues(alpha: 0.08),
        borderRadius: AppRadii.mdAll,
        child: InkWell(
          borderRadius: AppRadii.mdAll,
          onTap: () => unawaited(
            context.push(Routes.tour(place.id), extra: (place: place, city: pack.name, cityId: pack.id)),
          ),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Row(
              children: [
                const IconDisc(Iconsax.headphone, size: 40),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Guided tour',
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                      ),
                      Text(line, style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
                    ],
                  ),
                ),
                Icon(Iconsax.arrow_right_3, size: 16, color: AppColors.primary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The facts a guide section was written from, with their sources.
Future<void> showFactsSheet(
  BuildContext context, {
  required String title,
  required List<PackFact> facts,
}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (_) => DraggableScrollableSheet(
    expand: false,
    initialChildSize: 0.6,
    minChildSize: 0.35,
    maxChildSize: 0.95,
    builder: (context, scroll) => ListView(
      controller: scroll,
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.xl),
      children: [
        Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        const SizedBox(height: AppSpacing.xs),
        Text(
          'Every line in this part of the guide comes from these facts. A fact said by more sources, '
          'or seen recently, is trusted more.',
          style: TextStyle(fontSize: 12.5, height: 1.4, color: AppColors.textSecondary),
        ),
        const SizedBox(height: AppSpacing.md),
        for (final f in facts) FactTile(fact: f),
      ],
    ),
  ),
);

class FactTile extends StatelessWidget {
  const FactTile({super.key, required this.fact});

  final PackFact fact;

  @override
  Widget build(BuildContext context) {
    final f = fact;
    final scheme = Theme.of(context).colorScheme;
    final meta = [
      f.sources > 1 ? '${f.sources} sources' : '1 source',
      if (f.seen case final s?) 'seen ${DateFormat('MMM y').format(s.toLocal())}',
    ].join('  ·  ');
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: f.disputed ? AppColors.warning : AppColors.primary,
                shape: BoxShape.circle,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.sm + 2),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  f.text,
                  maxLines: 8,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13.5, height: 1.4),
                ),
                const SizedBox(height: 3),
                Wrap(
                  spacing: AppSpacing.xs + 2,
                  runSpacing: AppSpacing.xs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(meta, style: TextStyle(fontSize: 11.5, color: AppColors.textSecondary)),
                    if (f.disputed)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          color: AppColors.warning.withValues(alpha: 0.14),
                          borderRadius: AppRadii.pillAll,
                        ),
                        child: Text(
                          'Sources disagree',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: AppColors.warningText,
                          ),
                        ),
                      ),
                    for (final c in f.cites)
                      if (c.url != null)
                        Semantics(
                          link: true,
                          label: 'Open source: ${c.title}',
                          child: InkWell(
                            borderRadius: AppRadii.pillAll,
                            onTap: () => _openCite(context, c),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                borderRadius: AppRadii.pillAll,
                                border: Border.all(color: scheme.outlineVariant),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    c.kind == 'youtube' ? Iconsax.video_play : Iconsax.link_2,
                                    size: 11,
                                    color: AppColors.textSecondary,
                                  ),
                                  const SizedBox(width: 4),
                                  ConstrainedBox(
                                    constraints: const BoxConstraints(maxWidth: 160),
                                    child: Text(
                                      c.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SheetHeading extends StatelessWidget {
  const _SheetHeading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.sm),
    child: Text(
      text,
      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
    ),
  );
}

class _Note extends StatelessWidget {
  const _Note(this.text, {required this.warning});

  final String text;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final c = warning ? AppColors.warningText : AppColors.primary;
    return Container(
      margin: const EdgeInsets.only(top: AppSpacing.sm),
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm + 2, vertical: AppSpacing.sm),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.08), borderRadius: AppRadii.mdAll),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(warning ? Iconsax.warning_2 : Iconsax.lamp_on, size: 16, color: c),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 13, height: 1.35, color: AppColors.textPrimary),
            ),
          ),
        ],
      ),
    );
  }
}

class _IconBadge extends StatelessWidget {
  const _IconBadge({required this.icon, this.size = 40});

  final IconData icon;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: AppColors.primary.withValues(alpha: 0.1),
      borderRadius: BorderRadius.circular(size * 0.3),
    ),
    child: Icon(icon, size: size * 0.5, color: AppColors.primary),
  );
}
