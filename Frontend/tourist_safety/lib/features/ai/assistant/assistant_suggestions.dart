import 'package:flutter/foundation.dart';

/// What decides which starter questions are worth offering right now.
@immutable
class SuggestionContext {
  const SuggestionContext({
    required this.online,
    required this.hasLocalModel,
    this.city,
    this.guideCities = const {},
    this.nextStop,
    this.hasHealthConditions = false,
    required this.hour,
  });

  final bool online;
  final bool hasLocalModel;

  /// The city the traveller is in (last known), if any.
  final String? city;

  /// Cities whose guide is downloaded on this phone.
  final Set<String> guideCities;
  final String? nextStop;
  final bool hasHealthConditions;
  final int hour;

  bool get guideForCity =>
      city != null &&
      guideCities.any((c) => c.toLowerCase() == city!.toLowerCase());
  bool get night => hour >= 20 || hour < 5;
}

/// Starter questions that can actually be answered in the traveller's situation, balanced the way a
/// trip is: something to do, something to know, the plan, and safety where the moment calls for it.
///
/// * online: the server has maps, places and live data;
/// * offline with the city guide: ask about the guide, not live data;
/// * offline with only a model: general travel know-how and first aid;
/// * offline with nothing: only what the built-in emergency answer covers.
List<String> suggestionsFor(SuggestionContext c, {int max = 4}) {
  final out = <String>[];
  final city = c.city;
  final part = c.hour < 12 ? 'this morning' : (c.hour < 17 ? 'this afternoon' : 'this evening');

  if (c.online) {
    out.add(c.night ? 'Places still open near me' : "What's good to do $part?");
    out.add(city != null ? 'Tell me about $city' : 'Hidden gems near me');
    if (c.nextStop != null) out.add('Best way to get to ${c.nextStop}');
    out.add(city != null ? 'Local food to try in $city' : 'Local food to try');
    if (c.night) out.add('How do I get back to my stay safely?');
    out.add('Plan my day');
  } else if (c.hasLocalModel) {
    if (c.guideForCity) {
      out.add('Things to do in $city');
      out.add('Tell me about $city');
      out.add('Local food in $city');
      if (c.night) out.add('Which areas of $city should I avoid at night?');
      out.add('Hospitals and clinics in $city');
    } else {
      out.add('Tips for travelling in India');
      out.add('What should I do if I lose my passport?');
    }
    if (c.nextStop != null) out.add('What should I know before ${c.nextStop}?');
    if (c.hasHealthConditions) out.add('What should I avoid eating or doing, given my health?');
    out.add('First aid for heat stroke');
    out.add('Emergency numbers');
  } else {
    out.add('Emergency numbers');
  }

  final seen = <String>{};
  return [
    for (final s in out)
      if (seen.add(s)) s,
  ].take(max).toList();
}
