import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/net/connectivity_service.dart';
import '../assistant/city_context.dart';
import '../assistant/user_context.dart';
import 'city_guides.dart';

/// Why a guide is worth having on the phone.
enum GuideReason {
  /// The traveller is in this city now.
  here,

  /// The trip has a stop here soon.
  trip,

  /// The phone has an older version.
  update,
}

class GuideSuggestion {
  const GuideSuggestion(this.info, this.reason);

  final GuideInfo info;
  final GuideReason reason;

  /// For the guides screen: "You are here", "On your trip", "Newer version".
  String get label => switch (reason) {
    GuideReason.here => 'You are here',
    GuideReason.trip => 'On your trip',
    GuideReason.update => 'Newer version',
  };
}

String _norm(String s) => s.toLowerCase().replaceAll(RegExp('[^a-z]'), '');

/// Whether [place] (a geocoded city, an itinerary stop, a district) is [guideCity]. Exact after
/// normalising, or one contains the other ("New Delhi" and "Delhi", "Jaipur Rural" and "Jaipur").
bool sameCity(String guideCity, String place) {
  final a = _norm(guideCity), b = _norm(place);
  if (a.isEmpty || b.length < 3) return false;
  return a == b || b.contains(a) || (a.length >= 4 && a.contains(b));
}

/// The guides worth fetching: the city the traveller is in, then trip stops (in the order given),
/// then newer versions of guides already on the phone. A guide already current is left out.
List<GuideSuggestion> planGuides({
  required List<GuideInfo> available,
  required Map<String, GuideState> have,
  String? here,
  List<String> tripPlaces = const [],
}) {
  bool current(GuideInfo g) {
    final s = have[g.city];
    return s != null &&
        s.status != GuideStatus.failed &&
        s.version >= g.version;
  }

  final out = <GuideSuggestion>[];
  final added = <String>{};
  void add(GuideInfo g, GuideReason r) {
    if (!current(g) && added.add(g.city)) out.add(GuideSuggestion(g, r));
  }

  if (here != null) {
    for (final g in available) {
      if (sameCity(g.city, here)) add(g, GuideReason.here);
    }
  }
  for (final place in tripPlaces) {
    for (final g in available) {
      if (sameCity(g.city, place)) add(g, GuideReason.trip);
    }
  }
  for (final g in available) {
    if (have.containsKey(g.city)) add(g, GuideReason.update);
  }
  return out;
}

/// Keeps the guides the traveller needs on the phone, while the app is open: the city they are in,
/// the stops of their trip, and newer versions. Runs at start-up and when the server becomes
/// reachable, on Wi-Fi unless [wifiOnly] is false, at most every [every]. Each run fetches at most
/// [maxPerRun] guides (they are small, but it avoids a burst). A run on a closed app needs the
/// platform's background scheduler (WorkManager), which this does not use.
class GuideSync {
  GuideSync(
    this.guides, {
    this.wifiOnly = true,
    this.every = const Duration(hours: 6),
    this.maxPerRun = 3,
  });

  final CityGuides guides;
  final bool wifiOnly;
  final Duration every;
  final int maxPerRun;

  static const _lastRunKey = 'ai_guide_sync_at';
  StreamSubscription<NetState>? _sub;
  bool _running = false;
  Timer? _first;

  void start() {
    _first?.cancel();
    // Not in the first seconds: the app has more urgent work then.
    _first = Timer(const Duration(seconds: 25), () => unawaited(run()));
    _sub ??= ConnectivityService.instance.states
        .where((s) => !s.offline)
        .listen((_) => unawaited(run()));
  }

  void stop() {
    _first?.cancel();
    unawaited(_sub?.cancel());
    _sub = null;
  }

  /// One pass. [force] ignores the interval and the Wi-Fi rule (a traveller asked for it).
  /// Returns the guides that were fetched.
  Future<List<GuideSuggestion>> run({bool force = false}) async {
    if (_running) return const [];
    final net = ConnectivityService.instance.current;
    if (net.offline) return const [];
    if (!force &&
        wifiOnly &&
        net.transport != Transport.wifi &&
        net.transport != Transport.ethernet)
      return const [];
    final prefs = await SharedPreferences.getInstance();
    final last = prefs.getInt(_lastRunKey);
    if (!force &&
        last != null &&
        DateTime.now().millisecondsSinceEpoch - last < every.inMilliseconds)
      return const [];

    _running = true;
    final fetched = <GuideSuggestion>[];
    try {
      final available = await guides.available();
      final where = await CityContext.instance.current();
      final me = await UserContextService.instance.load();
      final plan = planGuides(
        available: available,
        have: guides.states.value,
        here: where.city,
        tripPlaces: me.tripPlaces,
      );
      for (final s in plan.take(maxPerRun)) {
        try {
          await guides.download(s.info);
          fetched.add(s);
        } catch (e) {
          debugPrint('[guides] sync: ${s.info.city} failed: $e');
        }
      }
      await prefs.setInt(_lastRunKey, DateTime.now().millisecondsSinceEpoch);
      if (fetched.isNotEmpty)
        debugPrint(
          '[guides] sync fetched ${fetched.map((s) => '${s.info.city} (${s.reason.name})').join(', ')}',
        );
    } catch (e) {
      debugPrint('[guides] sync failed: $e');
    } finally {
      _running = false;
    }
    return fetched;
  }
}
