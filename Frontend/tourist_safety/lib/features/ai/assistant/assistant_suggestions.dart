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

/// Starter questions that can actually be answered in the traveller's situation:
///
/// * online: the server has maps, places and live data, so "nearest hospital open now" works;
/// * offline with the city guide: ask about the guide ("hospitals in Jaipur"), not live data;
/// * offline with only a model: general safety and first aid;
/// * offline with nothing: only what the built-in emergency answer covers.
List<String> suggestionsFor(SuggestionContext c, {int max = 4}) {
  final out = <String>[];
  final city = c.city;

  if (c.online) {
    out.add('Nearest hospital open now');
    out.add(
      c.night
          ? 'How do I get back to my hotel safely tonight?'
          : 'Is it safe to walk here at night?',
    );
    if (c.nextStop != null) out.add('What should I know before ${c.nextStop}?');
    out.add('Emergency numbers');
    out.add('Common scams to watch for');
  } else if (c.hasLocalModel) {
    if (c.guideForCity) {
      out.add('Hospitals and clinics in $city');
      out.add('Common scams in $city');
      out.add('Which areas of $city should I avoid at night?');
    } else {
      out.add('How do I stay safe in a crowded market?');
      out.add('What should I do if I lose my passport?');
    }
    out.add('Emergency numbers');
    out.add('First aid for heat stroke');
    if (c.hasHealthConditions)
      out.add('What should I avoid eating or doing, given my health?');
    out.add('How does SOS work without internet?');
  } else {
    out.add('Emergency numbers');
  }

  final seen = <String>{};
  return [
    for (final s in out)
      if (seen.add(s)) s,
  ].take(max).toList();
}
