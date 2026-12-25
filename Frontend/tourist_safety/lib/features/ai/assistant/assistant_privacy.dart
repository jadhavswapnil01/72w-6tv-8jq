import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What the online assistant may be told about the traveller, beyond the question itself.
///
/// Emergency contacts are deliberately not a category: the server already has them from
/// registration (it can look them up by the signed-in user when a tool needs them), and no answer
/// needs a phone number sent to a language-model provider.
enum ShareCategory { location, health, itinerary }

enum ShareMode { never, ask, always }

/// How exact a position leaves the phone: none, the city name only, rounded to ~1 km, or as the phone knows it (~10 m).
enum LocationDetail { none, city, approximate, precise }

extension ShareCategoryLabel on ShareCategory {
  String get label => switch (this) {
    ShareCategory.location => 'your location',
    ShareCategory.health => 'your health conditions',
    ShareCategory.itinerary => 'your trip plans',
  };

  String get shortLabel => switch (this) {
    ShareCategory.location => 'location',
    ShareCategory.health => 'health conditions',
    ShareCategory.itinerary => 'trip plans',
  };
}

/// What one request is allowed to carry.
@immutable
class ShareDecision {
  const ShareDecision({
    this.categories = const {},
    this.location = LocationDetail.none,
  });

  static const none = ShareDecision();

  /// Health and itinerary only count when they are in here; location is described by [location].
  final Set<ShareCategory> categories;
  final LocationDetail location;

  bool get health => categories.contains(ShareCategory.health);
  bool get itinerary => categories.contains(ShareCategory.itinerary);

  /// Plain-language list for the "shared with the server" line under an answer.
  List<String> get summary => [
    switch (location) {
      LocationDetail.none => null,
      LocationDetail.city => 'city',
      LocationDetail.approximate => 'approximate location',
      LocationDetail.precise => 'precise location',
    },
    if (health) 'health conditions',
    if (itinerary) 'trip plans',
  ].whereType<String>().toList();
}

/// What a question needs, and what still has to be asked.
@immutable
class PrivacyPlan {
  const PrivacyPlan({
    required this.needed,
    required this.allowed,
    required this.toAsk,
    required this.baseCity,
  });

  final Set<ShareCategory> needed;
  final Set<ShareCategory> allowed;
  final Set<ShareCategory> toAsk;

  /// The city name goes with every question unless location is switched off.
  final bool baseCity;

  ShareDecision decide({
    Set<ShareCategory> grantedNow = const {},
    LocationDetail ceiling = LocationDetail.precise,
  }) {
    final ok = {...allowed, ...grantedNow};
    var location = baseCity ? LocationDetail.city : LocationDetail.none;
    if (ok.contains(ShareCategory.location)) {
      location = ceiling.index < LocationDetail.city.index
          ? LocationDetail.none
          : ceiling;
    }
    return ShareDecision(
      categories: {
        if (ok.contains(ShareCategory.health)) ShareCategory.health,
        if (ok.contains(ShareCategory.itinerary)) ShareCategory.itinerary,
      },
      location: location,
    );
  }
}

/// The traveller's sharing choices, kept on the phone.
class AssistantPrivacy {
  AssistantPrivacy._();

  static final instance = AssistantPrivacy._();

  /// Compatibility helper for the Privacy & account settings toggle.
  static Future<bool> shareProfile() async {
    await instance.load();
    return instance.modeOf(ShareCategory.health) == ShareMode.always &&
        instance.modeOf(ShareCategory.itinerary) == ShareMode.always;
  }

  static Future<void> setShareProfile(bool value) async {
    final mode = value ? ShareMode.always : ShareMode.ask;
    await instance.setMode(ShareCategory.health, mode);
    await instance.setMode(ShareCategory.itinerary, mode);
    await instance.setMode(ShareCategory.location, mode);
  }

  static const _prefix = 'ai_share_';
  static const _ceilingKey = 'ai_share_location_ceiling';

  final _modes = <ShareCategory, ShareMode>{
    // City name only unless a question needs "near me"; asked once, then remembered if wanted.
    ShareCategory.location: ShareMode.ask,
    ShareCategory.health: ShareMode.ask,
    ShareCategory.itinerary: ShareMode.ask,
  };
  var _ceiling = LocationDetail.precise;
  var _baseCity = true;
  Future<void>? _loaded;

  /// Bumps when a choice changes, for settings screens.
  final changes = ValueNotifier<int>(0);

  Future<void> load() => _loaded ??= () async {
    final prefs = await SharedPreferences.getInstance();
    for (final c in ShareCategory.values) {
      final saved = prefs.getString('$_prefix${c.name}');
      final mode = ShareMode.values.where((m) => m.name == saved).firstOrNull;
      if (mode != null) _modes[c] = mode;
    }
    final ceiling = prefs.getString(_ceilingKey);
    _ceiling =
        LocationDetail.values.where((d) => d.name == ceiling).firstOrNull ??
        LocationDetail.precise;
    _baseCity = prefs.getBool('${_prefix}base_city') ?? true;
  }();

  ShareMode modeOf(ShareCategory c) => _modes[c]!;
  LocationDetail get ceiling => _ceiling;
  bool get baseCity => _baseCity;

  Future<void> setMode(ShareCategory c, ShareMode mode) async {
    await load();
    _modes[c] = mode;
    await (await SharedPreferences.getInstance()).setString(
      '$_prefix${c.name}',
      mode.name,
    );
    changes.value++;
  }

  Future<void> setCeiling(LocationDetail d) async {
    await load();
    _ceiling = d;
    await (await SharedPreferences.getInstance()).setString(
      _ceilingKey,
      d.name,
    );
    changes.value++;
  }

  Future<void> setBaseCity(bool on) async {
    await load();
    _baseCity = on;
    await (await SharedPreferences.getInstance()).setBool(
      '${_prefix}base_city',
      on,
    );
    changes.value++;
  }

  /// What [question] needs and which of it is already allowed, still to ask, or refused.
  PrivacyPlan plan(String question) {
    final needed = {
      ...classify(question),
      // Allowed for good: every answer may fit the trip ("what now?", "I'm bored", "is it far?").
      if (modeOf(ShareCategory.itinerary) == ShareMode.always) ShareCategory.itinerary,
    };
    final allowed = <ShareCategory>{};
    final toAsk = <ShareCategory>{};
    for (final c in needed) {
      switch (modeOf(c)) {
        case ShareMode.never:
          break;
        case ShareMode.always:
          allowed.add(c);
        case ShareMode.ask:
          toAsk.add(c);
      }
    }
    return PrivacyPlan(
      needed: needed,
      allowed: allowed,
      toAsk: toAsk,
      baseCity: _baseCity && modeOf(ShareCategory.location) != ShareMode.never,
    );
  }
}

// --- What a question needs --------------------------------------------------------------------

/// About here, now, there, or getting somewhere: only right when it is known where they are.
final _needsLocation = RegExp(
  r"\b(near(by|est| me| here)?|closest|around( here| me)?|open now|directions?|how far|how long|where am i|my location|"
  r"here|there|now|right now|next|reach|get to|go to|going to|take me|way to|route|walk(ing)?|drive|auto|cab|taxi|bus|metro|"
  r"train|station|airport|traffic|weather|rain\w*|miss(ed)?|late|lost|bored|hungry|tired|"
  r"this (area|place|street|neighbou?rhood)|paas|nazdeek|kahan?|yahan?|wahan?|abhi|kaise ja\w*)\b|"
  r"नज़दीक|नजदीक|पास में|यहाँ|यहां|वहाँ|अभी|कहाँ|कहां",
  caseSensitive: false,
);

/// Asks for the nearest of something: only right from an exact, fresh position.
final _needsNearest = RegExp(
  r"\b(near(by|est| me| here)|closest|around (here|me)|close ?by|walking distance|where (is|are|can i (find|get|buy))|"
  r"(medical|chemist|pharmacy|atm|toilets?|washroom|hospital|clinic|petrol|bus stop|auto stand|taxi stand)|paas|nazdeek|aas ?paas)\b|"
  r"नज़दीक|नजदीक|पास में|आसपास|जवळ",
  caseSensitive: false,
);

bool asksForNearest(String question) => _needsNearest.hasMatch(question);

/// Words that only talk about their own body.
final _needsHealth = RegExp(
  r"\b(allerg\w*|asthma\w*|diabet\w*|medication|pregnan\w*|blood pressure|hypertension|heart|altitude|vaccin\w*|"
  r"dengue|malaria|sick|ill(ness)?|fever|safe to eat|street food|spicy|dehydrat\w*|heat ?stroke|bimar\w*)\b|बीमार|एलर्जी",
  caseSensitive: false,
);

/// Words that may be about their health, or only about a shop or a doctor to find.
final _healthOrShop = RegExp(r"\b(medic(ine|al)s?|doctor|pharmacy|chemist|hospital|clinic|dawai)\b|दवा", caseSensitive: false);
final _findsPlace = RegExp(
  r"\b(near\w*|closest|around|where|shops?|stores?|open|find|any|kahan?|paas|nazdeek)\b|पास|कहाँ|कहां",
  caseSensitive: false,
);

/// About their own journey, stay or day: right only with the plan at hand.
final _needsItinerary = RegExp(
  r"\b(my (trip|itinerary|plans?|schedule|route|stay|hotel|hostel|room|train|flight|bus|cab|ticket|seat|coach|berth|booking|"
  r"journey|check[ -]?(in|out))|our (trip|itinerary|plans?|hotel|train|flight|bus|tickets?)|tomorrow|tonight|"
  r"today'?s plan|next (stop|destination|city|train|bus|flight)|what('?s| is) next|(what|and) now|"
  r"what (should|can|could|do) (i|we) (do|see|visit|skip|pack|wear|carry)|plan (my|our|the|a|for) (day|trip|evening|morning|afternoon)|"
  r"after (this|that)|on (my|our|the) way|weather (there|at my)|pnr|wait(ing)?[ -]?list(ed)?|rac|platform|coach|seat|berth|"
  r"boarding|miss(ed)?|cancell?ed|running late|delayed|add .{2,40} (to|in) (my|our|the) (trip|plan|itinerary)|"
  r"(where|when) (am|are|is|do|does) (i|we|my|our)|meri (trip|train|flight|bus|seat)|mera (ticket|hotel|plan)|kal|aage kya)\b|"
  r"मेरी (यात्रा|ट्रेन|ट्रिप|फ्लाइट|बस|सीट)|मेरा (टिकट|होटल)|कल",
  caseSensitive: false,
);

/// Puts something into the trip or changes it: where they are now does not matter for that.
final _changesTrip = RegExp(
  r"^\W*(please |pls |can you |could you )?(add|put|note|save|change|move|remove|delete|update|cancel|book(ed)?)\b.*\b(trip|plan|itinerary)\b|"
  r"\b(trip|plan|itinerary) (me|mein|main|madhe|la)\b.*\b(daal|dal|jod|likh|add|taak|hata|badal)\w*",
  caseSensitive: false,
);

/// The categories [question] could not be answered well without. Deliberately narrow: a question
/// that does not need them does not get them.
Set<ShareCategory> classify(String question) => {
  if (_needsLocation.hasMatch(question) && (!_changesTrip.hasMatch(question) || asksForNearest(question))) ShareCategory.location,
  if (_needsHealth.hasMatch(question) || (_healthOrShop.hasMatch(question) && !_findsPlace.hasMatch(question)))
    ShareCategory.health,
  if (_needsItinerary.hasMatch(question)) ShareCategory.itinerary,
};

// --- Scrubbing text before it leaves the phone ------------------------------------------------

final _email = RegExp(r'[\w.+-]+@[\w-]+(\.[\w-]+)+');
final _aadhaar = RegExp(r'\b\d{4}[\s-]?\d{4}[\s-]?\d{4}\b');
final _pan = RegExp(r'\b[A-Z]{5}\d{4}[A-Z]\b');
final _card = RegExp(r'\b(?:\d[ -]?){13,19}\b');
final _phone = RegExp(
  r'(?<!\d)(?:\+?\d{1,3}[\s-]?)?(?:\(?\d{2,5}\)?[\s-]?){1,3}\d{3,5}(?!\d)',
);

/// Masks emails, phone numbers and ID-like numbers (Aadhaar, PAN, card numbers) in text that is
/// about to be sent to the server. Short numbers such as 112 are left alone.
String redact(String text) {
  // Longest patterns first: a 16-digit card number would otherwise lose its first 12 digits to Aadhaar.
  var out = text
      .replaceAll(_email, '[email]')
      .replaceAll(_pan, '[id]')
      .replaceAll(_card, '[number]')
      .replaceAll(_aadhaar, '[id]');
  out = out.replaceAllMapped(_phone, (m) {
    final digits = m[0]!.replaceAll(RegExp(r'\D'), '');
    return digits.length >= 10 ? '[phone]' : m[0]!;
  });
  return out;
}

/// A position rounded for [detail]: 2 decimals is ~1.1 km, 4 is ~11 m (finer than any phone knows it).
({double lat, double lon})? roundedPosition(
  double lat,
  double lon,
  LocationDetail detail,
) {
  double r(double v, int places) {
    var f = 1.0;
    for (var i = 0; i < places; i++) {
      f *= 10;
    }
    return (v * f).round() / f;
  }

  return switch (detail) {
    LocationDetail.none || LocationDetail.city => null,
    LocationDetail.approximate => (lat: r(lat, 2), lon: r(lon, 2)),
    LocationDetail.precise => (lat: r(lat, 4), lon: r(lon, 4)),
  };
}
