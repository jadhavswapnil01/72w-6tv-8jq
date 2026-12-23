// lib/features/map/way_on_map.dart
//
// "Directions", wherever it stands in the app: first our own map with the way there, its time and what is risky on it.
// The card there goes on to Google Maps, and Back returns to where the traveller came from.
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;

import '../../app/router.dart';
import '../near/near.dart';
import 'shown_route.dart';
import 'spot_card.dart';

/// A way somebody asked for: to [spot], or to a place known only by its Google id or its name.
@immutable
class WayAsked {
  const WayAsked(this.name, {this.spot, this.googleId, this.mode});

  final String name;
  final MapSpot? spot;
  final String? googleId;

  /// DRIVE or WALK. Null: on foot when it is close, else by car.
  final String? mode;
}

abstract final class WayOnMap {
  /// Waits here until the map shows it.
  static final asked = ValueNotifier<WayAsked?>(null);

  static VoidCallback? _back;

  /// The traveller was somewhere else in the app before the map: Back leads there.
  static bool get canGoBack => _back != null;

  /// Shows the way to a place, or to a [person] who needs help. Without [lat] and [lng] the map looks the place up.
  static void show(
    BuildContext? context,
    String name, {
    double? lat,
    double? lng,
    String? googleId,
    String? address,
    String? city,
    NearPlace? near,
    String? mode,
    bool person = false,
  }) {
    ShownRoute.current.value = null; // one way at a time
    asked.value = WayAsked(
      name,
      googleId: googleId,
      mode: mode,
      spot: lat == null || lng == null
          ? null
          : MapSpot(
              at: LatLng(lat, lng),
              name: name,
              address: address,
              city: city,
              googleId: googleId,
              near: near,
              person: person,
            ),
    );
    _openMap(context);
  }

  static void near(BuildContext context, NearPlace p) =>
      show(context, p.name, lat: p.lat, lng: p.lng, googleId: p.googleId, address: p.address, near: p);

  /// Draws a way that is known already (chosen in chat, or the places of a day).
  static void route(BuildContext context, ShownRoute r) {
    ShownRoute.current.value = r;
    _openMap(context);
  }

  static void _openMap(BuildContext? context) {
    final router = context == null ? appRouter : GoRouter.maybeOf(context);
    if (router == null) return;
    // Sheets and dialogs belong to the page that is left.
    router.routerDelegate.navigatorKey.currentState?.popUntil((r) => r.settings is Page);
    final from = router.routerDelegate.currentConfiguration;
    final onMap = from.uri.path == Routes.map && from.matches.length == 1;
    _back = onMap ? null : () => router.restore(from);
    router.go(Routes.map);
  }

  /// Back to the screen the way was asked on. False when there is none.
  static bool goBack() {
    final back = _back;
    _back = null;
    back?.call();
    return back != null;
  }

  /// The traveller went on by themselves.
  static void forget() => _back = null;
}
