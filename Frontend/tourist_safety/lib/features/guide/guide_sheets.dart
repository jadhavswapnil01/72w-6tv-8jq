import 'package:material_ui/material_ui.dart';
import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/theme/tokens.dart';
import '../../utils/app_colors.dart';
import '../../widgets/app_feedback.dart';
import '../ai/assistant/chat_v2_api.dart';
import 'city_pack.dart';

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

/// Opens Google Maps with directions to a point (or the place itself when it has a Google id).
Future<void> openDirections(
  BuildContext context, {
  required String name,
  double? lat,
  double? lng,
  String? googlePlaceId,
}) async {
  final Uri uri;
  if (lat != null && lng != null) {
    uri = Uri.https('www.google.com', '/maps/dir/', {
      'api': '1',
      'destination': '$lat,$lng',
      'destination_place_id': ?googlePlaceId,
    });
  } else {
    uri = Uri.https('www.google.com', '/maps/search/', {
      'api': '1',
      'query': name,
      'query_place_id': ?googlePlaceId,
    });
  }
  final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) AppFeedback.error(context, 'Could not open the map.');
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
  bool _added = false;

  Future<void> _addToTrip() async {
    final p = widget.place;
    final lat = p.lat, lng = p.lng;
    if (lat == null || lng == null || _adding) return;
    setState(() => _adding = true);
    try {
      final added = await ChatV2Api.instance.addTripStop(
        name: p.name,
        lat: lat,
        lng: lng,
        city: widget.pack.name,
      );
      if (!mounted) return;
      setState(() => _added = true);
      AppFeedback.success(
        context,
        added ? '${p.name} is on your trip.' : '${p.name} was already on your trip.',
      );
    } catch (e) {
      if (mounted) {
        AppFeedback.error(
          context,
          AppFeedback.friendly(e, fallback: 'Could not add it to your trip. Try again.'),
        );
      }
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.place;
    final scheme = Theme.of(context).colorScheme;
    final facts = widget.pack.factsAbout(p.id);
    final hours = p.field('hours') ?? p.hours;
    final rows = <(IconData, String, String)>[
      if (p.field('tickets') case final v?) (Iconsax.ticket, 'Tickets', v),
      if (hours != null) (Iconsax.clock, 'Timings', hours),
      if (p.field('time_needed') case final v?) (Iconsax.timer_1, 'Time needed', v),
      if (p.field('best_time') case final v?) (Iconsax.sun_1, 'Best time', v),
      if (p.field('how_to_reach') case final v?) (Iconsax.bus, 'How to reach', v),
    ];
    final highlights = p.list('highlights');
    final tips = p.list('tips');
    final warnings = p.list('warnings');
    final km = widget.km;

    return ListView(
      controller: widget.scroll,
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.xl),
      children: [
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
        if (p.about case final about?) ...[
          const SizedBox(height: AppSpacing.md),
          Text(about, style: const TextStyle(fontSize: 14.5, height: 1.45)),
        ],
        if (highlights.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.md),
          // Short highlights read best as chips; sentences as a list.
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
            for (final h in highlights.take(5))
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.xs + 2),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Icon(Iconsax.star_1, size: 14, color: AppColors.primary),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(h, style: const TextStyle(fontSize: 13.5, height: 1.4)),
                    ),
                  ],
                ),
              ),
        ],
        if (rows.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.lg),
          Container(
            decoration: BoxDecoration(
              color: scheme.surfaceContainer,
              borderRadius: AppRadii.lgAll,
              border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
            ),
            child: Column(
              children: [
                for (final (i, (icon, label, value)) in rows.indexed) ...[
                  if (i > 0)
                    Divider(height: 1, indent: 44, color: scheme.outlineVariant.withValues(alpha: 0.4)),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(icon, size: 18, color: AppColors.primary),
                        const SizedBox(width: AppSpacing.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                label,
                                style: TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
                              ),
                              const SizedBox(height: 1),
                              Text(value, style: const TextStyle(fontSize: 13.5, height: 1.35)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
        for (final t in tips.take(4)) _Note(t, warning: false),
        for (final w in warnings.take(4)) _Note(w, warning: true),
        const SizedBox(height: AppSpacing.lg),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: () => openDirections(
                  context,
                  name: p.name,
                  lat: p.lat,
                  lng: p.lng,
                  googlePlaceId: p.googlePlaceId,
                ),
                icon: const Icon(Iconsax.routing_2, size: 18),
                label: const Text('Directions'),
              ),
            ),
            if (p.lat != null && p.lng != null) ...[
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _added ? null : _addToTrip,
                  icon: _adding
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(_added ? Iconsax.tick_circle : Iconsax.add_circle, size: 18),
                  label: Text(_added ? 'On your trip' : 'Add to trip'),
                ),
              ),
            ],
          ],
        ),
        if (facts.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.xl),
          _SheetHeading('What the sources say', count: facts.length),
          for (final f in facts.take(8)) FactTile(fact: f),
        ],
      ],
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
  const _SheetHeading(this.text, {this.count});

  final String text;
  final int? count;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.sm),
    child: Text(
      count == null ? text : '$text ($count)',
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
