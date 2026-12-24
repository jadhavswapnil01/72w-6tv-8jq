// lib/features/map/map_spot.dart
//
// Any place on the map: a name tapped there, a point somebody held, a search result, a medical shop near here, a stop of the trip.
import 'package:flutter/foundation.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../core/places/free_picture.dart';
import '../../core/places/place_photos.dart' show PhotoPlace;
import '../../core/places/places_client.dart';
import '../../core/places/point_name.dart';
import '../guide/city_pack.dart' show distanceKm;
import '../near/near.dart';
import '../trips/trip_plan.dart';
import 'shown_route.dart';
import 'zones_v2.dart';

@immutable
class MapSpot {
  const MapSpot({
    required this.at,
    this.name,
    this.address,
    this.city,
    this.googleId,
    this.placeId,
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
      placeId = null,
      picture = p.picture,
      near = p,
      held = false,
      person = false;

  MapSpot.ofDay(RouteStop s) : this(at: s.at, name: s.name, googleId: s.googleId, picture: s.picture);

  /// A place of the trip.
  MapSpot.ofTrip(TripSpot p, this.at, {bool stay = false})
    : name = p.name,
      address = p.address,
      city = p.city,
      googleId = p.gplace,
      placeId = p.placeId,
      picture = null,
      near = null,
      kind = stay ? NearKind.hotel : null,
      held = false,
      person = false;

  final LatLng at;

  /// Null while it is being looked up.
  final String? name;
  final String? address;
  final String? city;
  final String? googleId;

  /// Its number in our guide.
  final int? placeId;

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

  MapSpot renamed(String to) => MapSpot(
    at: at,
    name: to,
    address: address,
    city: city,
    googleId: googleId,
    placeId: placeId,
    picture: picture,
    near: near,
    kind: kind,
    held: held,
  );

  /// The same place wherever it was found: Google's id, else the point (about 10 m).
  String get key => googleId ?? '${at.latitude.toStringAsFixed(4)},${at.longitude.toStringAsFixed(4)}';

  TripSpot toTrip() =>
      TripSpot(name: name ?? 'Pinned place', address: address, city: city, lat: at.latitude, lng: at.longitude, gplace: googleId, placeId: placeId);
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
  final hit = places.where((x) => x.name.isNotEmpty && distanceKm(at.latitude, at.longitude, x.latitude, x.longitude) <= 0.035).firstOrNull;
  final around = [?p.area, if (p.city != p.area && p.city != p.name) ?p.city].join(', ');
  return MapSpot(
    at: at,
    name: hit?.name ?? p.name ?? 'Pinned place',
    address: hit?.address ?? (around.isNotEmpty ? around : '${at.latitude.toStringAsFixed(4)}, ${at.longitude.toStringAsFixed(4)}'),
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
