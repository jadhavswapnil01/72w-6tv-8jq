// lib/features/best_plans/poster_page.dart
//
// A poster of a tour, photographed: what it offers, as a card like the others, a day of their own past the same places, and, with
// their yes, the offer for others too. The photo is read and not kept.
import 'dart:async';
import 'dart:typed_data';

import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../core/net/connectivity_service.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/motion.dart';
import '../../utils/app_colors.dart';
import '../../widgets/app_feedback.dart';
import '../../widgets/app_page.dart';
import '../ai/assistant/chat_v2_api.dart';
import '../ai/assistant/photo_picker.dart';
import 'best_plan_page.dart';
import 'best_plans.dart';
import 'best_plans_page.dart' show OffersHead, lastPlace;
import '../trips/trip_api.dart';
import '../trips/trip_towns.dart';
import 'offer_card.dart';

/// Takes the photo, then opens the page that reads it. Small print needs a large picture.
Future<void> readPoster(BuildContext context, {PlanTown? town}) async {
  final photo = await pickPhotoForSaarthi(context, maxWidth: 2000, quality: 88, touchUp: false);
  if (photo == null || !context.mounted) return;
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => PosterPage(photo: photo, town: town),
    ),
  );
}

class PosterPage extends StatefulWidget {
  const PosterPage({super.key, required this.photo, this.town});

  final Uint8List photo;
  final PlanTown? town;

  @override
  State<PosterPage> createState() => _PosterPageState();
}

class _PosterPageState extends State<PosterPage> {
  late Uint8List _photo = widget.photo;
  PosterRead? _read;
  String? _none;
  bool _shared = false;
  int _turn = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_look());
  }

  Future<void> _look() async {
    final turn = ++_turn;
    setState(() {
      _none = null;
      _read = null;
      _shared = false;
    });
    PosterRead? read;
    String? none;
    try {
      read = await BestPlansApi.instance.poster(_photo, town: widget.town, at: await lastPlace());
      if (read.offers.isEmpty) none = 'No tour found on this photo. Go closer, so that the small print is sharp.';
    } on ChatV2Exception catch (e) {
      debugPrint('[plans] poster not read: $e');
      none = e.message;
    } catch (e) {
      debugPrint('[plans] poster not read: $e');
      none = ConnectivityService.instance.current.offline ? 'Reading a poster needs the internet.' : 'Saarthi could not be reached.';
    }
    if (!mounted || turn != _turn) return;
    setState(() {
      _read = read;
      _none = none;
    });
  }

  Future<void> _another() async {
    final photo = await pickPhotoForSaarthi(context, maxWidth: 2000, quality: 88, touchUp: false);
    if (photo == null || !mounted) return;
    _photo = photo;
    await _look();
  }

  Future<void> _share() async {
    setState(() => _shared = true);
    try {
      await BestPlansApi.instance.sharePoster(_read!.id!);
    } catch (e) {
      debugPrint('[plans] poster not shared: $e');
      if (!mounted) return;
      setState(() => _shared = false);
      AppFeedback.error(context, e is ChatV2Exception ? e.message : 'That did not reach Saarthi. Try again.');
    }
  }

  /// Its places as a day of their own, on the day the trip is in that town.
  Future<void> _openDay(TourOffer o, PlanTown town) async {
    final plan = (await TripApi.instance.kept())?.plan;
    if (!mounted) return;
    final day = plan == null ? null : dayIn(plan, town: town.name, cityId: town.id, from: DateUtils.dateOnly(DateTime.now()));
    await openOwnDay(context, o.title, o.known, town, day: day, unknown: [for (final s in o.stops) if (!s.known) s.name]);
  }

  @override
  Widget build(BuildContext context) => AppPage(
    title: 'A poster',
    fallbackRoute: Routes.plans,
    bodyBuilder: (context, inset) => ListView(
      padding: inset,
      children: [
        ClipRRect(
          borderRadius: AppRadii.lgAll,
          child: SizedBox(
            height: 210,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image.memory(
                  _photo,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  semanticLabel: 'The poster',
                  errorBuilder: (_, _, _) => ColoredBox(color: AppColors.surfaceVariant),
                ),
                if (_read == null && _none == null)
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: LinearProgressIndicator(minHeight: 4, color: AppColors.primary, backgroundColor: AppColors.surface),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        SwapFade(
          child: KeyedSubtree(key: ValueKey((_turn, _read == null, _none)), child: _body()),
        ),
      ],
    ),
  );

  Widget _body() {
    if (_none case final none?) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PointLine(icon: Iconsax.info_circle, text: none, maxLines: 4),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            children: [
              FilledButton.tonalIcon(
                onPressed: () => unawaited(_another()),
                icon: const Icon(Iconsax.camera, size: 18),
                label: const Text('Another photo'),
              ),
              TextButton(onPressed: () => unawaited(_look()), child: const Text('Try again')),
            ],
          ),
        ],
      );
    }
    final read = _read;
    if (read == null) {
      return const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PointLine(icon: Iconsax.scan, text: 'Reading the poster: places, prices and numbers'),
          PointLine(icon: Iconsax.shield_tick, text: 'The photo is read and not kept'),
        ],
      );
    }
    final town = read.town;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const OffersHead('What it offers', from: 'your photo'),
        for (final o in read.offers)
          OfferCard(
            o,
            town: town?.name,
            poster: true,
            onOwn: town == null || o.known.length < 2 ? null : () => unawaited(_openDay(o, town)),
          ),
        if (read.id != null && town?.id != null)
          SwapFade(
            alignment: Alignment.center,
            child: _shared
                ? const PointLine(
                    key: ValueKey('shared'),
                    icon: Iconsax.tick_circle,
                    text: 'Thank you. It is looked at first, then others see it too.',
                  )
                : Column(
                    key: const ValueKey('share'),
                    children: [
                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: OutlinedButton.icon(
                          onPressed: () => unawaited(_share()),
                          icon: const Icon(Iconsax.people, size: 18),
                          label: const Text('Let other travellers see this offer'),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text('Without your name and without the photo', style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
                    ],
                  ),
          ),
      ],
    );
  }
}
