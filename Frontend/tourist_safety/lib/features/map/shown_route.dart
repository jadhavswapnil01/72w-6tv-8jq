import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/places/free_picture.dart';
import 'trip_roads.dart';

/// A place on the way; [googleId] and [picture] are for its card.
@immutable
class RouteStop {
  const RouteStop(this.at, this.name, {this.googleId, this.picture});

  final LatLng at;
  final String name;
  final String? googleId;
  final FreePicture? picture;
}

/// A way to go that was chosen in chat, or the places of one day: the main map draws it with a summary chip until the
/// traveller closes it.
@immutable
class ShownRoute {
  const ShownRoute({
    required this.label,
    required this.line,
    required this.destination,
    this.minutes,
    this.km,
    this.mode,
    this.stops = const [],
    this.origin,
    this.via,
    this.zones = 0,
    this.clear = true,
  });

  /// Several places in the order of the day, with straight lines until their roads are known ([onRoads]).
  factory ShownRoute.day(String label, List<RouteStop> stops) => ShownRoute(
    label: label,
    line: [for (final s in stops) s.at],
    destination: stops.last,
    origin: stops.first.at,
    stops: stops,
  );

  /// "Safest", "Fastest", "Safest and fastest"... or "Day in Jaipur".
  final String label;
  final int? minutes;
  final double? km;
  final List<LatLng> line;

  /// Where it goes: the point and its name.
  final RouteStop destination;
  final List<RouteStop> stops;
  final LatLng? origin;

  /// The waypoint that makes Maps take this way.
  final LatLng? via;

  /// walk | drive | two_wheeler; null leaves it to Google Maps.
  final String? mode;

  /// How many risk zones it passes; [clear] when none of them is avoid or danger.
  final int zones;
  final bool clear;

  /// The same places joined by the roads between them; [legs] in the order of [stops], null where none is known.
  ShownRoute onRoads(List<RoadLeg?> legs) {
    final all = legs.length == stops.length - 1 && legs.every((l) => l?.seconds != null);
    return ShownRoute(
      label: label,
      destination: destination,
      origin: origin,
      stops: stops,
      mode: mode,
      line: [
        for (final (i, l) in legs.indexed)
          if (l != null && l.onRoad) ...l.line else ...[stops[i].at, stops[i + 1].at],
      ],
      minutes: all ? (legs.fold<int>(0, (sum, l) => sum + l!.seconds!) / 60).round() : null,
      km: all ? legs.fold<double>(0, (sum, l) => sum + l!.km) : null,
    );
  }

  /// Opens Google Maps directions along this way.
  Future<bool> openInMaps() {
    String ll(LatLng p) => '${p.latitude},${p.longitude}';
    HapticFeedback.selectionClick();
    final between = stops.length > 2
        ? stops.sublist(1, stops.length - 1).take(8).map((s) => ll(s.at)).join('|')
        : via == null
        ? null
        : ll(via!);
    return launchUrl(
      Uri.https('www.google.com', '/maps/dir/', {
        'api': '1',
        'origin': ?origin == null ? null : ll(origin!),
        'destination': ll(destination.at),
        'waypoints': ?between,
        'travelmode': ?switch (mode) {
          null => null,
          'drive' => 'driving',
          'two_wheeler' => 'two-wheeler',
          _ => 'walking',
        },
      }),
      mode: LaunchMode.externalApplication,
    );
  }

  /// The way on the map, the latest first; null when nothing is shown.
  static final current = ValueNotifier<ShownRoute?>(null);
}
