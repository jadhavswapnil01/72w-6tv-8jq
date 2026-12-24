// lib/features/map/spot_card.dart
//
// One card for every place on the map that is not a stop of the trip: a name tapped on the map, a point somebody held,
// a search result, a medical shop near here. What it is, the way there, and the things to do with it.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/places/free_picture.dart';
import '../../core/places/place_photos.dart' show PhotoPlace;
import '../../core/places/places_client.dart';
import '../../core/places/point_name.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/place_picture.dart';
import '../../utils/app_colors.dart';
import '../../widgets/loading_skeleton.dart';
import '../guide/city_pack.dart' show distanceKm;
import '../near/near.dart';
import '../near/near_row.dart';
import '../trips/trip_plan.dart';
import 'google_maps.dart';
import 'shown_route.dart';
import 'spot_photos.dart';
import 'stop_card.dart';
import 'zone_line.dart';
import 'zones_v2.dart';

@immutable
class MapSpot {
  const MapSpot({
    required this.at,
    this.name,
    this.address,
    this.city,
    this.googleId,
    this.picture,
    this.near,
    this.kind,
    this.held = false,
    this.person = false,
  });

  MapSpot.near(NearPlace p, NearKind this.kind)
    : at = LatLng(p.lat, p.lng),
      name = p.name,
      address = p.address,
      city = null,
      googleId = p.googleId,
      picture = p.picture,
      near = p,
      held = false,
      person = false;

  MapSpot.ofDay(RouteStop s) : this(at: s.at, name: s.name, googleId: s.googleId, picture: s.picture);

  final LatLng at;

  /// Null while it is being looked up.
  final String? name;
  final String? address;
  final String? city;
  final String? googleId;

  /// The free photo of our guide, when it knows the place.
  final FreePicture? picture;

  /// Opening times, stars and phone when it was found with "Show on map".
  final NearPlace? near;
  final NearKind? kind;

  /// The traveller held the map here: the point is theirs, so they can name it.
  final bool held;

  /// Somebody who needs help, not a place: nothing to add to the trip or to ask about.
  final bool person;

  /// How its photos are found; null while nobody knows what stands here.
  PhotoPlace? get photos => switch (name) {
    final n? => (googleId: googleId, name: n, lat: at.latitude, lng: at.longitude),
    null => null,
  };

  /// A place that people take photos of: no point somebody marked, and nobody who needs help.
  bool get pictured => !person && (!held || googleId != null);

  MapSpot renamed(String to) =>
      MapSpot(at: at, name: to, address: address, city: city, googleId: googleId, picture: picture, near: near, kind: kind, held: held);

  TripSpot toTrip() => TripSpot(
    name: name ?? 'Pinned place',
    address: address,
    city: city,
    lat: at.latitude,
    lng: at.longitude,
    gplace: googleId,
  );
}

/// What stands where somebody held the map: the place itself when one is within 35 m, else the road or the area.
Future<MapSpot> lookUpSpot(LatLng at) async {
  final point = pointName(at.latitude, at.longitude);
  final places = await PlacesClient.shared
      .searchNearby(latitude: at.latitude, longitude: at.longitude, radiusMeters: 40, maxResults: 3, namesOnly: true)
      .timeout(const Duration(seconds: 6))
      .catchError((Object e) {
        debugPrint('[map] nothing found at the point: $e');
        return const <PlaceSummary>[];
      });
  final p = await point;
  final hit = places
      .where((x) => x.name.isNotEmpty && distanceKm(at.latitude, at.longitude, x.latitude, x.longitude) <= 0.035)
      .firstOrNull;
  final around = [?p.area, if (p.city != p.area && p.city != p.name) ?p.city].join(', ');
  return MapSpot(
    at: at,
    name: hit?.name ?? p.name ?? 'Pinned place',
    address: hit?.address ??
        (around.isNotEmpty ? around : '${at.latitude.toStringAsFixed(4)}, ${at.longitude.toStringAsFixed(4)}'),
    city: p.city,
    googleId: hit?.id,
    held: true,
  );
}

/// The strongest zone in force at [at] now, or null.
ZoneV2? zoneAt(LatLng at, Iterable<ZoneV2> zones, {DateTime? now}) {
  final t = now ?? DateTime.now();
  ZoneV2? best;
  for (final z in zones) {
    final level = z.levelAt(t);
    if (level == null || !z.contains(at.latitude, at.longitude)) continue;
    if (best == null || level.index > best.levelAt(t)!.index) best = z;
  }
  return best;
}

/// The strongest zone in force now that a way leads through, or null. What is drawn from years of old news is left out:
/// it says something about a district, not about the road.
ZoneV2? zoneOnWay(List<LatLng> line, Iterable<ZoneV2> zones, {DateTime? now}) {
  final t = now ?? DateTime.now();
  ZoneV2? best;
  for (final z in zones) {
    final level = z.levelAt(t);
    if (level == null || z.history) continue;
    if ((best == null || level.index > best.levelAt(t)!.index) && z.crossedBy(line)) best = z;
  }
  return best;
}

class SpotCard extends StatelessWidget {
  const SpotCard({
    super.key,
    required this.spot,
    required this.way,
    required this.mode,
    required this.onMode,
    required this.onClose,
    required this.onAdd,
    required this.onRemind,
    required this.onAsk,
    this.onRename,
    this.adding = false,
    this.zone,
    this.onZone,
    this.onTrip,
    this.onSeeStop,
    this.risk,
    this.onRisk,
    this.forWay = false,
    this.back = false,
  });

  final MapSpot spot;
  final StopWay way;
  final String mode;
  final ValueChanged<String> onMode;
  final VoidCallback onClose;
  final VoidCallback onAdd;
  final VoidCallback onRemind;
  final VoidCallback onAsk;
  final VoidCallback? onRename;

  /// It is on its way onto the trip.
  final bool adding;
  final ZoneV2? zone;
  final VoidCallback? onZone;

  /// The item when the place is already on the trip.
  final TripItem? onTrip;
  final VoidCallback? onSeeStop;

  /// The strongest zone the way leads through now, when the place itself does not lie in it.
  final ZoneV2? risk;
  final VoidCallback? onRisk;

  /// The traveller asked for the way here: going on to Google Maps comes first, the rest is small.
  final bool forWay;

  /// Closing goes back to the screen the way was asked on.
  final bool back;

  @override
  Widget build(BuildContext context) {
    final s = spot, z = zone, near = spot.near;
    final color = s.kind?.color ?? AppColors.primary;
    final sign = IconDisc(
      s.kind?.icon ??
          (s.person
              ? Iconsax.user
              : s.held
              ? Icons.push_pin_outlined
              : Iconsax.location),
      color: s.person ? AppColors.error : color,
      size: 42,
    );
    final head = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // On the way there the map needs the room: the photo is small.
        if (forWay) SightThumb(s.picture, sign: sign, size: 42, large: s.photos) else sign,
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
                  if (s.held && s.name != null && onRename != null)
                    IconButton(
                      tooltip: 'Give it your own name',
                      visualDensity: VisualDensity.compact,
                      onPressed: onRename,
                      icon: Icon(Iconsax.edit_2, size: 16, color: AppColors.textSecondary),
                    ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                s.address ?? s.city ?? s.kind?.label ?? 'On the map',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, height: 1.3, color: AppColors.textSecondary),
              ),
            ],
          ),
        ),
        IconButton.filledTonal(
          tooltip: back ? 'Back' : 'Close',
          onPressed: onClose,
          icon: Icon(back ? Icons.arrow_back_rounded : Icons.close_rounded, size: 19),
        ),
      ],
    );
    void maps() => unawaited(openGoogleMaps(s.at, googleId: s.googleId, mode: mode));
    final wide = FilledButton.styleFrom(
      minimumSize: const Size.fromHeight(46),
      shape: RoundedRectangleBorder(borderRadius: AppRadii.mdAll),
    );
    return MapCard(
      photos: SpotPhotos(s.photos, free: s.picture, wanted: s.pictured && !forWay),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.md, AppSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // While the name is on its way the same lines shimmer; closing works all the time.
            if (s.name == null) LoadingSkeleton(child: head) else head,
            if (near != null) ...[const SizedBox(height: AppSpacing.sm), NearFacts(place: near.withoutWay(), size: 13)],
            if (z != null) ...[const SizedBox(height: AppSpacing.md), ZoneLine(zone: z, onTap: onZone)],
            const SizedBox(height: AppSpacing.md),
            WayRow(way: way, mode: mode, onMode: onMode),
            if (risk case final r?) ...[
              const SizedBox(height: AppSpacing.md),
              ZoneLine(zone: r, onTheWay: true, onTap: onRisk),
            ],
            const SizedBox(height: AppSpacing.md),
            if (forWay)
              FilledButton.icon(
                onPressed: maps,
                icon: const Icon(Iconsax.export_3, size: 18),
                label: const Text('Open in Google Maps'),
                style: wide,
              )
            else if (onTrip case final it?)
              FilledButton.tonalIcon(
                onPressed: onSeeStop,
                icon: const Icon(Iconsax.tick_circle, size: 18),
                label: Text(it.start == null ? 'On your trip' : 'On your trip: ${whenText(it.start)}'),
                style: wide,
              )
            else
              FilledButton.icon(
                onPressed: s.name == null || adding ? null : onAdd,
                icon: adding
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Iconsax.add_circle, size: 18),
                label: Text(adding ? 'Adding' : 'Add to trip'),
                style: wide,
              ),
            if (!s.person) ...[
              const SizedBox(height: AppSpacing.sm),
              Row(
                children: [
                  if (!forWay)
                    _Tool(Iconsax.export_3, 'Google Maps', maps)
                  else if (onTrip != null)
                    _Tool(Iconsax.tick_circle, 'On your trip', onSeeStop)
                  else
                    _Tool(Iconsax.add_circle, adding ? 'Adding' : 'Add to trip', s.name == null || adding ? null : onAdd),
                  if (near?.dial case final d?) _Tool(Iconsax.call, 'Call', () => unawaited(openDialer(d))),
                  _Tool(Iconsax.notification, 'Remind me', onRemind),
                  _Tool(Iconsax.message_question, 'Ask', onAsk),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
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
            Icon(icon, size: 21, color: AppColors.primary),
            const SizedBox(height: 4),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
            ),
          ],
        ),
      ),
    ),
  );
}
