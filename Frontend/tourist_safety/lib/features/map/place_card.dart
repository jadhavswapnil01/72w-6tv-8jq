// lib/features/map/place_card.dart
//
// One card for every place on the map: a name tapped there, a point somebody held, a search result, a medical shop near here, a stop
// of the trip. First what it is and whether it is open, for a stop its part in the trip, then the way there and what only Saarthi
// knows. The buttons stay in reach under it.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/motion.dart';
import '../../core/ui/place_picture.dart';
import '../../utils/app_colors.dart';
import '../../utils/trip_dates.dart';
import '../../widgets/loading_skeleton.dart';
import '../guide/city_pack.dart' show cleanGuideText;
import '../guide/guide_sheets.dart' show placeIcon;
import '../near/near.dart';
import '../near/near_row.dart';
import '../photo_ideas/ideas_sheet.dart';
import '../trips/trip_plan.dart';
import '../trips/trip_widgets.dart';
import 'google_maps.dart';
import 'live_way.dart';
import 'map_spot.dart';
import 'place_info.dart';
import 'spot_photos.dart';
import 'stop_pins.dart';
import 'way_row.dart';
import 'zone_line.dart';
import 'zones_v2.dart';

/// What a stop of the trip has on top of any other place.
@immutable
class StopPart {
  const StopPart({
    required this.number,
    required this.when,
    required this.phase,
    this.item,
    this.hint,
    this.score,
    this.scoreWord,
    this.aqi,
    this.degrees,
    this.onMark,
    this.onItem,
    this.onEdit,
    this.onRemove,
    this.onRefresh,
  });

  /// On its pin.
  final int number;
  final String when;
  final TripPhase phase;

  /// Null while the plan is being read.
  final TripItem? item;

  /// The most important thing Saarthi noticed about it.
  final TripSuggestion? hint;

  /// How safe it is there, 0 to 100, and the air and the warmth.
  final int? score;
  final String? scoreWord;
  final int? aqi;
  final double? degrees;

  /// Null when it cannot be ticked yet.
  final ValueChanged<TripMark?>? onMark;

  /// All of it: booking, notes, price.
  final VoidCallback? onItem;
  final VoidCallback? onEdit;
  final VoidCallback? onRemove;

  /// Null while the scores are being refreshed.
  final VoidCallback? onRefresh;
}

class PlaceCard extends StatefulWidget {
  const PlaceCard({
    super.key,
    required this.spot,
    this.info,
    this.trip,
    required this.way,
    required this.mode,
    required this.onMode,
    required this.onClose,
    this.onChoice,
    this.onDirections,
    this.onStart,
    this.onAdd,
    this.adding = false,
    this.onRemind,
    this.onAsk,
    this.onRename,
    this.saved = false,
    this.onSave,
    this.zone,
    this.onZone,
    this.onTrip,
    this.onSeeStop,
    this.risk,
    this.onRisk,
    this.fits,
    this.rooms,
    this.onRooms,
    this.onGuide,
    this.forWay = false,
    this.back = false,
  });

  final MapSpot spot;

  /// Comes a moment after the card.
  final PlaceInfo? info;

  /// It is a stop of the trip.
  final StopPart? trip;
  final StopWay way;

  /// DRIVE or WALK: the way drawn on the map.
  final String mode;
  final ValueChanged<String> onMode;
  final VoidCallback onClose;

  /// One of several ways there.
  final ValueChanged<WayChoice>? onChoice;

  /// Shows the whole way on the map.
  final VoidCallback? onDirections;

  /// Goes along the way on our map; null without a way or a position.
  final VoidCallback? onStart;
  final VoidCallback? onAdd;

  /// It is on its way onto the trip.
  final bool adding;
  final VoidCallback? onRemind;
  final VoidCallback? onAsk;
  final VoidCallback? onRename;
  final bool saved;
  final VoidCallback? onSave;
  final ZoneV2? zone;
  final VoidCallback? onZone;

  /// The item when the place is already on the trip.
  final TripItem? onTrip;
  final VoidCallback? onSeeStop;

  /// The strongest zone the way leads through now, when the place itself does not lie in it.
  final ZoneV2? risk;
  final VoidCallback? onRisk;

  /// "4:30 pm to 6 pm": a visit still goes into today.
  final String? fits;

  /// The nights to look for a room, "3 to 5 Jan", for a place to stay.
  final String? rooms;
  final VoidCallback? onRooms;
  final VoidCallback? onGuide;

  /// The traveller asked for the way here: the map needs the room, going on to Google Maps comes first, the rest is small.
  final bool forWay;

  /// Closing goes back to where the card or the way was asked for.
  final bool back;

  @override
  State<PlaceCard> createState() => _PlaceCardState();
}

class _PlaceCardState extends State<PlaceCard> {
  bool _more = false;

  MapSpot get _spot => widget.spot;

  /// What is known of it now: the search that found it, then what the server says.
  NearPlace get _facts {
    final n = _spot.near, i = widget.info, live = i != null && i.fromGoogle;
    return NearPlace(
      name: _spot.name ?? '',
      lat: _spot.at.latitude,
      lng: _spot.at.longitude,
      openNow: live && i.openNow != null ? i.openNow : n?.openNow,
      opens: live && i.openNow != null ? i.opens : n?.opens,
      closes: live && i.openNow != null ? i.closes : n?.closes,
      hours: n?.hours,
      phone: i?.phone ?? n?.phone,
      rating: i?.rating ?? n?.rating,
      ratings: i?.ratings ?? n?.ratings,
      price: i?.price ?? n?.price,
      emergency: n?.emergency ?? false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    final w = widget, s = _spot, facts = _facts, info = w.info;
    final hasFacts = facts.opening() != null || facts.rating != null || facts.price != null || facts.emergency;
    const gap = SizedBox(height: AppSpacing.md);
    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * (MediaQuery.textScalerOf(context).scale(1) > 1.2 ? 0.74 : 0.62)),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: AppRadii.xlAll,
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.14), blurRadius: 28, offset: const Offset(0, 8))],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: _Edge(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SpotPhotos(s.photos, free: s.picture ?? info?.guide?.picture, placeId: s.placeId, wanted: s.pictured && !w.forWay),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.md),
                      // What comes later pushes nothing about: the card grows upward, the buttons stay under the finger.
                      child: AnimatedSize(
                        duration: still ? Duration.zero : AppMotion.medium,
                        curve: AppMotion.standard,
                        alignment: Alignment.topCenter,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // While the name is on its way the same lines shimmer; closing works all the time.
                            if (s.name == null) LoadingSkeleton(child: _head()) else _head(),
                            if (info?.shut case final shut?) ...[
                              const SizedBox(height: AppSpacing.sm),
                              _Line(Iconsax.close_circle, 'Closed $shut', color: AppColors.errorText),
                            ] else if (hasFacts) ...[
                              const SizedBox(height: AppSpacing.sm),
                              NearFacts(place: facts, size: 13),
                            ],
                            if (w.trip case final t? when !w.forWay) ...[gap, _StopPart(t)],
                            if (w.zone case final z?) ...[gap, ZoneLine(zone: z, onTap: w.onZone)],
                            gap,
                            WayRow(way: w.way, mode: w.mode, onMode: w.onMode, onChoice: w.forWay ? w.onChoice : null),
                            if (w.risk case final r?) ...[gap, ZoneLine(zone: r, onTheWay: true, onTap: w.onRisk)],
                            if (!w.forWay) ..._known(gap),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Padding(padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.md), child: _buttons(facts)),
        ],
      ),
    );
  }

  // ------------------------------------------------------------------------------------------------ what it is

  Widget _head() {
    final w = widget, s = _spot, t = w.trip, guide = w.info?.guide;
    final color = s.kind?.color ?? AppColors.primary;
    final sign = t != null
        ? StopPinIcon(t.number, side: 48)
        : IconDisc(
            s.kind?.icon ??
                (s.person
                    ? Iconsax.user
                    : guide != null
                    ? placeIcon(guide.category)
                    : s.held
                    ? Icons.push_pin_outlined
                    : Iconsax.location),
            color: s.person ? AppColors.error : color,
            size: 42,
          );
    final type = s.person ? null : w.info?.type ?? s.kind?.label ?? guide?.categoryLabel;
    final where = s.address ?? s.city;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // On the way there the map needs the room: the photo is small.
        if (w.forWay && t == null) SightThumb(s.picture ?? guide?.picture, sign: sign, size: 42, large: s.photos) else sign,
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      s.name ?? 'Finding the name',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 17.5, fontWeight: FontWeight.w800, height: 1.2),
                    ),
                  ),
                  if (s.held && s.name != null && w.onRename != null)
                    IconButton(
                      tooltip: 'Give it your own name',
                      visualDensity: VisualDensity.compact,
                      onPressed: w.onRename,
                      icon: Icon(Iconsax.edit_2, size: 16, color: AppColors.textSecondary),
                    ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                [?type, ?where].isEmpty ? 'On the map' : [?type, ?where].join('  ·  '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, height: 1.3, color: AppColors.textSecondary),
              ),
            ],
          ),
        ),
        if (w.onSave != null && !s.person) _SaveButton(saved: w.saved, onTap: s.name == null ? null : w.onSave!),
        IconButton.filledTonal(
          tooltip: w.back ? 'Back' : 'Close',
          onPressed: w.onClose,
          icon: Icon(w.back ? Icons.arrow_back_rounded : Icons.close_rounded, size: 19),
        ),
      ],
    );
  }

  // ------------------------------------------------------------------------------------------------ what only Saarthi knows

  Iterable<Widget> _known(Widget gap) {
    final w = widget, info = w.info, guide = info?.guide, t = w.trip;
    String? short(String? v) {
      final said = v == null ? '' : cleanGuideText(v);
      return said.isEmpty ? null : said;
    }

    final tiles = [
      if (short(guide?.field('time_needed')) case final v?) (Iconsax.timer_1, 'Time needed', v),
      if (short(guide?.field('best_time')) case final v?) (Iconsax.sun_1, 'Best time', v),
      if (short(guide?.field('tickets')) case final v?) (Iconsax.ticket, 'Tickets', v),
    ];
    final points = [
      for (final h in guide?.list('highlights') ?? const <String>[])
        if (short(h) case final v?) v,
    ];
    final hours = short(guide?.field('hours')) ?? guide?.hours;
    final warning = short(guide?.list('warnings').firstOrNull), idea = short(info?.photoIdea);
    final rest = <Widget>[
      if (t != null && (t.score != null || t.aqi != null || t.degrees != null))
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.md),
          child: GlanceGrid([
            if (t.score case final v?) Glance(Iconsax.shield_tick, 'Safety', '${t.scoreWord ?? 'Score'} · $v', color: _scoreColor(v)),
            if (t.aqi case final v?) Glance(Iconsax.wind, 'Air quality', 'AQI $v'),
            if (t.degrees case final v?) Glance(Iconsax.sun_1, 'Temperature', '${v.round()} C'),
          ]),
        ),
      if (hours != null) PointLine(icon: Iconsax.clock, text: hours),
      for (final p in points.take(3)) PointLine(icon: Iconsax.star, text: p),
      if (idea != null) PointLine(icon: Iconsax.camera, text: idea, color: AppColors.info),
      if (warning != null) PointLine(icon: Iconsax.warning_2, text: warning, color: AppColors.warning),
      if (w.onGuide != null && guide != null)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: DetailsLink(label: 'All about it in the guide', icon: Iconsax.book_1, onTap: w.onGuide!),
        ),
      if (guide != null && w.spot.name != null)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: DetailsLink(
            label: 'Photo ideas',
            icon: Iconsax.camera,
            onTap: () => unawaited(
              showPhotoIdeasAt(context, w.spot.name!, w.spot.at.latitude, w.spot.at.longitude, placeId: w.spot.placeId, googleId: w.spot.googleId),
            ),
          ),
        ),
    ];
    if (tiles.isEmpty && w.fits == null && info?.likes == null && rest.isEmpty) return const [];
    return [
      gap,
      if (info?.likes case final l?) ...[
        _Line(Iconsax.heart, l),
        if (tiles.isNotEmpty || rest.isNotEmpty || w.fits != null) const SizedBox(height: AppSpacing.sm),
      ],
      if (w.fits case final f?) ...[
        _Line(Iconsax.tick_circle, 'Fits today, $f', color: AppColors.successText),
        if (tiles.isNotEmpty || rest.isNotEmpty) const SizedBox(height: AppSpacing.sm),
      ],
      if (tiles.isNotEmpty) _Tiles(tiles),
      if (rest.isNotEmpty) ...[
        if (_more) ...[gap, ...rest],
        Align(
          child: TextButton.icon(
            onPressed: () {
              HapticFeedback.selectionClick();
              setState(() => _more = !_more);
            },
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
            iconAlignment: IconAlignment.end,
            icon: AnimatedRotation(
              turns: _more ? 0.5 : 0,
              duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.short,
              child: const Icon(Icons.keyboard_arrow_down_rounded, size: 18),
            ),
            label: Text(_more ? 'Less' : 'What Saarthi knows'),
          ),
        ),
      ],
    ];
  }

  // ------------------------------------------------------------------------------------------------ what can be done

  Widget _buttons(NearPlace facts) {
    final w = widget, s = _spot, on = w.onTrip, site = w.info?.website;
    void maps() => unawaited(openGoogleMaps(s.at, googleId: s.googleId, mode: w.mode));
    final wide = FilledButton.styleFrom(
      minimumSize: const Size.fromHeight(46),
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
      shape: RoundedRectangleBorder(borderRadius: AppRadii.mdAll),
    );
    Widget words(String t) => Text(t, maxLines: 1, overflow: TextOverflow.ellipsis);
    final add = FilledButton.icon(
      onPressed: s.name == null || w.adding ? null : w.onAdd,
      icon: w.adding
          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
          : const Icon(Iconsax.add_circle, size: 18),
      label: words(w.adding ? 'Adding' : 'Add to trip'),
      style: wide,
    );
    final way = FilledButton.icon(
      onPressed: w.onDirections,
      icon: const Icon(Iconsax.direct_right, size: 18),
      label: words('Directions'),
      style: wide,
    );
    final first = w.forWay && w.onStart != null
        ? FilledButton.icon(onPressed: w.onStart, icon: const Icon(Iconsax.play, size: 18), label: words('Start'), style: wide)
        : w.forWay
        ? FilledButton.icon(onPressed: maps, icon: const Icon(Iconsax.export_3, size: 18), label: words('Open in Google Maps'), style: wide)
        : w.trip != null
        ? way
        : on != null
        ? FilledButton.tonalIcon(
            onPressed: w.onSeeStop,
            icon: const Icon(Iconsax.tick_circle, size: 18),
            label: words(on.start == null ? 'On your trip' : 'On your trip: ${whenText(on.start)}'),
            style: wide,
          )
        : add;
    final tools = <Widget>[
      if (w.forWay && on != null)
        _Tool(Iconsax.tick_circle, 'On your trip', w.onSeeStop)
      else if (w.forWay && w.trip == null)
        _Tool(Iconsax.add_circle, w.adding ? 'Adding' : 'Add to trip', s.name == null || w.adding ? null : w.onAdd)
      else if (!w.forWay && w.trip == null)
        _Tool(Iconsax.direct_right, 'Directions', w.onDirections),
      if (facts.dial case final d?) _Tool(Iconsax.call, 'Call', () => unawaited(openDialer(d))),
      if (site != null && !w.forWay)
        _Tool(Iconsax.global, 'Website', () => unawaited(launchUrl(Uri.parse(site), mode: LaunchMode.externalApplication))),
      if (w.onRemind != null) _Tool(Iconsax.notification, 'Remind me', w.onRemind),
      if (w.onAsk != null) _Tool(Iconsax.message_question, 'Ask', w.onAsk),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: first),
            if (w.forWay && w.onStart != null) ...[
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: maps,
                  icon: const Icon(Iconsax.export_3, size: 18),
                  label: const FittedBox(fit: BoxFit.scaleDown, child: Text('Google Maps', maxLines: 1)),
                  style: wide,
                ),
              ),
            ],
            if (w.rooms case final r? when !w.forWay) ...[
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: w.onRooms,
                  icon: const Icon(Icons.hotel_outlined, size: 18),
                  label: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      words('See rooms'),
                      Text(
                        r,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11, height: 1.2, fontWeight: FontWeight.w500),
                      ),
                    ],
                  ),
                  style: wide,
                ),
              ),
            ],
          ],
        ),
        if (!s.person && tools.isNotEmpty) ...[const SizedBox(height: AppSpacing.xs), Row(children: tools)],
        // Google's rules: where its words stand away from its map, its name stands with them.
        if ((w.info?.fromGoogle ?? false) && !w.forWay)
          Text(
            'Hours, stars and phone from Google Maps',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 10.5, color: AppColors.textSecondary),
          ),
      ],
    );
  }
}

Color _scoreColor(int s) => s >= 85
    ? const Color(0xFF0E9F6E)
    : s >= 70
    ? const Color(0xFFD99A00)
    : s >= 50
    ? const Color(0xFFEA7A12)
    : AppColors.error;

/// The part of the trip: when, the booking, what Saarthi noticed, and the tick.
class _StopPart extends StatelessWidget {
  const _StopPart(this.t);

  final StopPart t;

  @override
  Widget build(BuildContext context) {
    final it = t.item, mark = it?.mark, hint = t.hint;
    final (phase, tint) = switch (t.phase) {
      _ when mark != null => (markText(it!), mark == TripMark.done ? AppColors.success : AppColors.textSecondary),
      TripPhase.current => ('Now', AppColors.success),
      TripPhase.upcoming => ('Coming up', AppColors.primary),
      TripPhase.past => ('Past', AppColors.textSecondary),
      TripPhase.undated => ('No day yet', AppColors.warning),
    };
    final booking = [if (it?.ref case final r?) 'Booking $r', if (it?.seat case final s?) 'Seat $s'].join('  ·  ');
    return Container(
      padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.xs, AppSpacing.xs, AppSpacing.sm),
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: 0.06),
        borderRadius: AppRadii.mdAll,
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.14)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Iconsax.calendar_1, size: 16, color: AppColors.primary),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  t.when,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(color: tint.withValues(alpha: 0.13), borderRadius: BorderRadius.circular(AppRadii.pill)),
                child: Text(
                  phase,
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
                ),
              ),
              PopupMenuButton<VoidCallback>(
                tooltip: 'More options',
                icon: const Icon(Iconsax.more, size: 19),
                onSelected: (f) => f(),
                itemBuilder: (_) => [
                  if (t.onEdit case final f?)
                    PopupMenuItem(
                      value: f,
                      child: const ListTile(leading: Icon(Iconsax.edit_2), title: Text('Edit this stop'), dense: true),
                    ),
                  if (t.onItem case final f?)
                    PopupMenuItem(
                      value: f,
                      child: const ListTile(leading: Icon(Iconsax.ticket), title: Text('Booking and notes'), dense: true),
                    ),
                  if (t.onRefresh case final f?)
                    PopupMenuItem(
                      value: f,
                      child: const ListTile(leading: Icon(Iconsax.refresh), title: Text('Refresh safety scores'), dense: true),
                    ),
                  if (t.onRemove case final f?)
                    PopupMenuItem(
                      value: f,
                      child: ListTile(
                        leading: Icon(Iconsax.trash, color: AppColors.error),
                        title: Text('Remove from trip', style: TextStyle(color: AppColors.error)),
                        dense: true,
                      ),
                    ),
                ],
              ),
            ],
          ),
          if (booking.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.xs, right: AppSpacing.sm),
              child: _Line(Iconsax.ticket, booking, onTap: t.onItem),
            ),
          if (hint != null)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.xs, right: AppSpacing.sm),
              child: _Line(hint.warn ? Iconsax.warning_2 : Iconsax.lamp_on, hint.title, color: hint.warn ? AppColors.warning : null, onTap: t.onItem),
            ),
          if (t.onMark case final set?)
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.sm),
              child: SwapFade(
                alignment: AlignmentDirectional.centerStart,
                child: mark != null
                    ? Align(
                        key: const ValueKey('marked'),
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton.icon(
                          onPressed: () => set(null),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.only(right: AppSpacing.sm),
                          ),
                          icon: const Icon(Iconsax.undo, size: 16),
                          label: const Text('Open again'),
                        ),
                      )
                    : Row(
                        key: const ValueKey('open'),
                        children: [
                          for (final (m, icon, word) in const [
                            (TripMark.done, Iconsax.tick_circle, 'Done'),
                            (TripMark.skipped, Iconsax.next, 'Skip'),
                          ]) ...[
                            if (m == TripMark.skipped) const SizedBox(width: AppSpacing.sm),
                            Expanded(
                              child: FilledButton.tonalIcon(
                                onPressed: () => set(m),
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size.fromHeight(38),
                                  visualDensity: VisualDensity.compact,
                                  shape: RoundedRectangleBorder(borderRadius: AppRadii.mdAll),
                                ),
                                icon: Icon(icon, size: 16),
                                label: Text(word),
                              ),
                            ),
                          ],
                        ],
                      ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Fades the last lines out while there is more below them, so that a cut card says it goes on.
class _Edge extends StatefulWidget {
  const _Edge({required this.child});

  final Widget child;

  @override
  State<_Edge> createState() => _EdgeState();
}

class _EdgeState extends State<_Edge> {
  bool _more = false;

  bool _see(ScrollMetrics m) {
    final more = m.extentAfter > 6;
    if (more != _more && mounted) setState(() => _more = more);
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme.surface;
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) => n.depth == 0 && _see(n.metrics), // the photos scroll too
      child: NotificationListener<ScrollUpdateNotification>(
        onNotification: (n) => n.depth == 0 && _see(n.metrics),
        child: Stack(
          children: [
            widget.child,
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 36,
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _more ? 1 : 0,
                  duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.short,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [c.withValues(alpha: 0), c]),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A sign and a few words; a chevron when there is more behind it.
class _Line extends StatelessWidget {
  const _Line(this.icon, this.text, {this.color, this.onTap});

  final IconData icon;
  final String text;
  final Color? color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: AppRadii.smAll,
    child: Padding(
      padding: EdgeInsets.symmetric(vertical: onTap == null ? 1 : 6),
      child: Row(
        children: [
          Icon(icon, size: 16, color: color ?? AppColors.primary),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, height: 1.3, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
            ),
          ),
          if (onTap != null) Icon(Iconsax.arrow_right_3, size: 14, color: AppColors.textSecondary),
        ],
      ),
    ),
  );
}

/// Up to three short facts beside each other: a sign, the value, what it is.
class _Tiles extends StatelessWidget {
  const _Tiles(this.tiles);

  final List<(IconData, String, String)> tiles;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, (icon, label, value)) in tiles.indexed) ...[
            if (i > 0) const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: AppSpacing.sm),
                decoration: BoxDecoration(color: scheme.surfaceContainer, borderRadius: AppRadii.mdAll),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(icon, size: 13, color: AppColors.primary),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 10.5, color: AppColors.textSecondary),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      value,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, height: 1.25, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The bookmark. It answers under the finger; the list is on the search page of the map.
class _SaveButton extends StatelessWidget {
  const _SaveButton({required this.saved, required this.onTap});

  final bool saved;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: saved ? 'Saved. Tap to remove.' : 'Save this place',
    isSelected: saved,
    onPressed: onTap,
    icon: AnimatedSwitcher(
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.short,
      transitionBuilder: (child, a) => ScaleTransition(
        scale: Tween(begin: 0.6, end: 1.0).animate(a),
        child: FadeTransition(opacity: a, child: child),
      ),
      child: Icon(
        saved ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
        key: ValueKey(saved),
        size: 22,
        color: saved ? AppColors.primary : AppColors.textSecondary,
      ),
    ),
  );
}

class _Tool extends StatelessWidget {
  const _Tool(this.icon, this.label, this.onTap);

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Expanded(
    child: InkWell(
      borderRadius: AppRadii.mdAll,
      onTap: onTap == null
          ? null
          : () {
              HapticFeedback.selectionClick();
              onTap!();
            },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm, horizontal: 2),
        child: Column(
          children: [
            Icon(icon, size: 21, color: onTap == null ? AppColors.textHint : AppColors.primary),
            const SizedBox(height: 4),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
            ),
          ],
        ),
      ),
    ),
  );
}
