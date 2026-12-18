import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

/// A way to go that the traveller chose in chat ("On the map"): the main map draws it with a summary
/// chip until they close it or start the trip in Maps.
@immutable
class ShownRoute {
  const ShownRoute({
    required this.label,
    required this.minutes,
    required this.km,
    required this.line,
    required this.destination,
    required this.mode,
    this.origin,
    this.via,
    this.zones = 0,
    this.clear = true,
  });

  /// "Safest", "Fastest", "Safest and fastest"...
  final String label;
  final int minutes;
  final double km;
  final List<LatLng> line;

  /// Where it goes: the point and its name.
  final ({LatLng at, String name}) destination;
  final LatLng? origin;

  /// The waypoint that makes Maps take this way.
  final LatLng? via;

  /// walk | drive | two_wheeler
  final String mode;

  /// How many risk zones it passes; [clear] when none of them is avoid or danger.
  final int zones;
  final bool clear;

  /// Opens Google Maps directions along this way.
  Future<bool> openInMaps() {
    String ll(LatLng p) => '${p.latitude},${p.longitude}';
    HapticFeedback.selectionClick();
    return launchUrl(
      Uri.https('www.google.com', '/maps/dir/', {
        'api': '1',
        'origin': ?origin == null ? null : ll(origin!),
        'destination': ll(destination.at),
        'waypoints': ?via == null ? null : ll(via!),
        'travelmode': switch (mode) {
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
