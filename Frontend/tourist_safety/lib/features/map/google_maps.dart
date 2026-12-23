// lib/features/map/google_maps.dart
//
// What goes on to Google Maps: only from our own map, or when a place cannot be shown there.
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:url_launcher/url_launcher.dart';

/// Directions to [to] with the voice and the turns; [mode] is the way chosen on our map (DRIVE or WALK).
Future<bool> openGoogleMaps(LatLng to, {String? googleId, String? mode}) => launchUrl(
  Uri.https('www.google.com', '/maps/dir/', {
    'api': '1',
    'destination': '${to.latitude},${to.longitude}',
    'destination_place_id': ?googleId,
    'travelmode': ?switch (mode) {
      'WALK' => 'walking',
      'DRIVE' => 'driving',
      _ => null,
    },
  }),
  mode: LaunchMode.externalApplication,
);

/// A place or a kind of place known only by its words.
Future<bool> searchGoogleMaps(String words) => launchUrl(
  Uri.https('www.google.com', '/maps/search/', {'api': '1', 'query': words}),
  mode: LaunchMode.externalApplication,
);
