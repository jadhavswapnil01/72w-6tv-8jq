import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:saarthi_core/saarthi_core.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../utils/app_colors.dart';
import '../ai/rag/city_guides_service.dart';
import '../home/trip_today_card.dart' show pickTripFocus, TripPhase;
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
  ({CityPack pack, String kicker})? _pick;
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

  Future<({CityPack pack, String kicker})?> _choose() async {
    final packs = CityPacks.instance;
    try {
      final at = await SaarthiCore.getLastEstimate();
      if (at != null) {
        final here = await packs.near(at.lat, at.lon, withinKm: 25);
        if (here != null) return (pack: here, kicker: 'You are in');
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
      if (p != null) return (pack: p, kicker: kicker);
    }
    for (final key in ['city', 'name']) {
      final n = stop[key];
      if (n is String) {
        final p = await packs.named(n);
        if (p != null) return (pack: p, kicker: kicker);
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
              child: _Card(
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
