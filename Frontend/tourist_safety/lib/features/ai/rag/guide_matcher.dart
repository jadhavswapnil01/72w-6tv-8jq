// NEW FILE -> lib/features/ai/rag/guide_matcher.dart
//
// Picks city guides for a traveller from (1) where they are now and (2) their itinerary.
// Replaces the exact-lowercase-equality match in OfflineSetup._downloadLocalGuide.

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../services/api_service.dart';
import '../assistant/city_context.dart';
import 'city_guides.dart';

@immutable
class GuideCandidates {
  const GuideCandidates({this.here = const [], this.itinerary = const []});

  /// Names the geocoder gave for the current position (locality, area, district, state).
  final List<String> here;

  /// Cities (or destination names) from the itinerary.
  final List<String> itinerary;

  bool get isEmpty => here.isEmpty && itinerary.isEmpty;

  static Future<GuideCandidates> gather() async {
    final where = await CityContext.instance.current();
    final itinerary = <String>[];
    try {
      final data = await ApiService().getMyItinerary().timeout(
        const Duration(seconds: 8),
      );
      for (final d
          in ((data['destinations'] as List?) ?? const []).whereType<Map>()) {
        final city = (d['city'] as String?)?.trim();
        final name = (d['name'] as String?)?.trim();
        if (city != null && city.isNotEmpty) {
          itinerary.add(city);
        } else if (name != null && name.isNotEmpty) {
          itinerary.add(name);
        }
      }
    } catch (e) {
      debugPrint('[guides] itinerary not available: $e');
    }
    return GuideCandidates(here: where.candidates, itinerary: itinerary);
  }
}

@immutable
class GuideSuggestion {
  const GuideSuggestion(this.info, this.reason);

  final GuideInfo info;

  /// "You are here" or "On your itinerary".
  final String reason;
}

abstract final class GuideMatcher {
  /// Words that say "this is an administrative unit", not a different place.
  static const _noise = {
    'city',
    'district',
    'municipal',
    'corporation',
    'urban',
    'division',
    'tehsil',
    'tahsil',
    'taluka',
    'taluk',
    'metropolitan',
    'region',
    'rural',
    'cantonment',
    'ncr',
    'mc',
    'nagar',
    'palika',
  };

  /// Old names, suburbs-as-districts and merged cities, to one canonical key.
  /// Extend freely; keys are already normalised (lower case, letters and single spaces).
  static const _aliases = {
    'new delhi': 'delhi',
    'delhi ncr': 'delhi',
    'central delhi': 'delhi',
    'south delhi': 'delhi',
    'pimpri chinchwad': 'pune',
    'pimpri': 'pune',
    'chinchwad': 'pune',
    'haveli': 'pune',
    'poona': 'pune',
    'bangalore': 'bengaluru',
    'bangalore urban': 'bengaluru',
    'bengaluru urban': 'bengaluru',
    'bombay': 'mumbai',
    'mumbai suburban': 'mumbai',
    'navi mumbai': 'mumbai',
    'thane': 'mumbai',
    'calcutta': 'kolkata',
    'madras': 'chennai',
    'gurgaon': 'gurugram',
    'trivandrum': 'thiruvananthapuram',
    'cochin': 'kochi',
    'ernakulam': 'kochi',
    'banaras': 'varanasi',
    'benares': 'varanasi',
    'kashi': 'varanasi',
    'allahabad': 'prayagraj',
    'mysore': 'mysuru',
    'simla': 'shimla',
    'baroda': 'vadodara',
    'poona city': 'pune',
    'panjim': 'panaji',
    'pondicherry': 'puducherry',
    'vizag': 'visakhapatnam',
    'ahmadabad': 'ahmedabad',
  };

  static String canon(String raw) {
    final words = raw
        .toLowerCase()
        .replaceAll(RegExp('[^a-z ]'), ' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty && !_noise.contains(w))
        .toList();
    final key = words.join(' ');
    return _aliases[key] ?? key;
  }

  /// True when [said] names [place], also by its other name ("mysore" for "Mysuru").
  static bool says(String said, String place) {
    if (place.length < 3) return false;
    final low = said.toLowerCase(), own = canon(place);
    return low.contains(place.toLowerCase()) ||
        _aliases.entries.any((e) => e.value == own && RegExp('\\b${e.key}\\b').hasMatch(low));
  }

  /// The guide in [guides] for [candidate]: same canonical name, else a guide whose whole
  /// name appears as words in the candidate ("Pune Cantonment Board" -> Pune).
  static GuideInfo? match(String candidate, List<GuideInfo> guides) {
    final c = canon(candidate);
    if (c.isEmpty) return null;
    for (final g in guides) {
      if (canon(g.city) == c) return g;
    }
    final words = c.split(' ').toSet();
    for (final g in guides) {
      final gw = canon(g.city).split(' ').where((w) => w.isNotEmpty).toSet();
      if (gw.isNotEmpty && gw.every(words.contains)) return g;
    }
    return null;
  }

  /// Guides to offer, current place first, then the itinerary; guides already on the phone
  /// (and duplicates) left out.
  static List<GuideSuggestion> suggest(
    CityGuides guides,
    List<GuideInfo> available,
    GuideCandidates c,
  ) {
    final out = <GuideSuggestion>[];
    final seen = <String>{};
    void add(List<String> names, String reason) {
      for (final n in names) {
        final g = match(n, available);
        if (g == null ||
            guides.states.value.containsKey(g.city) ||
            !seen.add(g.city))
          continue;
        out.add(GuideSuggestion(g, reason));
      }
    }

    add(c.here, 'You are here');
    add(c.itinerary, 'On your itinerary');
    return out;
  }
}
