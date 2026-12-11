import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';

import '../../app/routes.dart';

/// Turns `saarthi://…` links and push/notification route strings into router locations.
/// Links never trigger actions by themselves; they only open screens.
class DeepLinks {
  DeepLinks({required void Function(String location) go, DateTime Function()? clock})
      : _go = go,
        _clock = clock ?? DateTime.now;

  static const scheme = 'saarthi';
  static const _dedupeWindow = Duration(seconds: 2);

  final void Function(String location) _go;
  final DateTime Function() _clock;
  StreamSubscription<Uri>? _sub;
  String? _lastLink;
  DateTime? _lastAt;

  /// Route for a `saarthi:` link (`saarthi://groups/g1` or `saarthi:///groups/g1`);
  /// unknown paths open home; other schemes return null.
  static String? routeFor(Uri uri) {
    if (uri.scheme.toLowerCase() != scheme) return null;
    final segments = [
      if (uri.host.isNotEmpty) uri.host,
      ...uri.pathSegments.where((s) => s.isNotEmpty),
    ];
    final path = '/${segments.map(Uri.encodeComponent).join('/')}';
    if (!Routes.isKnown(path)) return Routes.home;
    return path; // external links never carry parameters (a push/notification payload may: see routeForPayload)
  }

  /// Route for an app route string from a push payload (`data.route`) or a
  /// local-notification payload.
  static String? routeForPayload(String? route) {
    if (route == null || route.isEmpty || !route.startsWith('/')) return null;
    final uri = Uri.tryParse(route);
    if (uri == null || uri.hasScheme) return null;
    return Routes.isKnown(uri.path) ? route : Routes.home;
  }

  void handle(Uri uri) {
    final route = routeFor(uri);
    if (route == null) return;
    final now = _clock();
    final key = uri.toString();
    if (key == _lastLink && _lastAt != null && now.difference(_lastAt!) < _dedupeWindow) return;
    _lastLink = key;
    _lastAt = now;
    _go(route);
  }

  void handlePayload(String? route) {
    final location = routeForPayload(route);
    if (location != null) _go(location);
  }

  /// Starts listening for links (cold-start link and links while running).
  Future<void> start() async {
    final links = AppLinks();
    _sub ??= links.uriLinkStream.listen(handle, onError: (Object e) => debugPrint('[DeepLinks] $e'));
    try {
      final initial = await links.getInitialLink();
      if (initial != null) handle(initial);
    } catch (e) {
      debugPrint('[DeepLinks] initial link failed: $e');
    }
  }

  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
  }
}
