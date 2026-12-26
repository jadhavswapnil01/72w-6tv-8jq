import 'package:flutter/foundation.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart'
    show FunctionCallResponse, Tool;
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/router.dart' show rootNavigatorKey;
import '../../../app/routes.dart';
import '../../../core/location/app_location.dart';
import '../../../core/location/location_service.dart' show LocationService;
import '../../guide/city_pack.dart';
import '../../guide/tour/tour.dart';
import '../../location/share_location.dart';
import '../../map/google_maps.dart';
import '../../map/way_on_map.dart';
import '../../reminders/time_reminders.dart' show reminderWords;
import '../../reminders/when_said.dart';
import '../../trips/trip_api.dart';
import '../rag/city_guides_service.dart';
import 'assistant_tool_data.dart';
import 'chat_actions.dart' show scheduleReminder, screenRoute;
import 'city_context.dart';
import 'guide_answer.dart' show askGuides;
import 'user_context.dart';

export '../../reminders/time_reminders.dart' show reminderWords;

/// A result the traveller can act on, drawn under the step: "Call 112" with a Call button. Nothing
/// happens until they tap it.
class ToolCard {
  const ToolCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.actionLabel,
    required this.action,
    this.second,
    this.urgent = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String actionLabel;
  final Future<void> Function() action;

  /// A second, smaller action drawn as an icon button: Call next to Directions.
  final ({IconData icon, String label, Future<void> Function() run})? second;

  /// For an emergency: it does not wait until the answer is written.
  final bool urgent;
}

/// One thing the assistant did while answering, shown above the answer ("Looked up the city guide").
class ToolStep {
  ToolStep(this.label);

  /// Present tense while it runs, past tense when it is [done].
  String label;
  bool done = false;
  bool failed = false;
  List<ToolCard> cards = const [];

  ToolCard? get card => cards.firstOrNull;
}

/// The steps of the answer being written now. The assistant tab shows them; a chat reply written by
/// `@saarthi` runs without tools, so nothing lands here for it.
class ToolActivity {
  ToolActivity._();

  static final instance = ToolActivity._();

  final steps = ValueNotifier<List<ToolStep>>(const []);

  void begin() => steps.value = const [];

  ToolStep start(String label) {
    final s = ToolStep(label);
    steps.value = [...steps.value, s];
    return s;
  }

  void touch() => steps.value = [...steps.value];
}

/// The phone numbers the assistant may offer on the dialer.
const emergencyNumbers = {
  '112': 'Emergency (all services)',
  '100': 'Police',
  '101': 'Fire',
  '102': 'Ambulance',
  '108': 'Ambulance (emergency)',
  '1091': 'Women helpline',
  '1363': 'Tourist helpline',
};

/// What the tools do. Injected so tests run them without a phone.
class ToolHost {
  const ToolHost({
    this.searchGuide = _searchGuide,
    this.currentCity = _currentCity,
    this.dial = _dial,
    this.openMap = _openMap,
    this.searchMap = _searchMap,
    this.shareLocation = _shareLocation,
    this.now = DateTime.now,
    this.tripNotes = _tripNotes,
    this.trip = _trip,
    this.position = _position,
    this.exact = _exact,
    this.packs = _packs,
    this.tour = _tour,
    this.contacts = _contacts,
    this.score = _score,
    this.open = _open,
    this.route = _route,
    this.routeTo = _routeTo,
    this.remind = _remind,
  });

  final Future<List<String>> Function(String query) searchGuide;
  final Future<String?> Function() currentCity;
  final Future<bool> Function(String number) dial;
  final Future<bool> Function(String destination) openMap;
  final Future<bool> Function(String query) searchMap;

  /// Opens the share sheet with a map link to where the phone is; false when no position is known.
  final Future<bool> Function() shareLocation;
  final DateTime Function() now;
  final Future<String?> Function() tripNotes;

  /// The trip plan kept on the phone (the last one the server sent).
  final Future<TripView?> Function() trip;
  final Future<LatLng?> Function() position;

  /// Where they stand, only when it is exact and new enough to be read out to somebody who has to find them.
  final Future<LatLng?> Function() exact;

  /// The city guides on the phone.
  final Future<List<CityPack>> Function() packs;

  /// The tour of a place kept on the phone, else the one in its city guide.
  final Future<Tour?> Function(int placeId, PackPlace? pack) tour;
  final Future<List<Contact>> Function() contacts;

  /// The guardian's last safety reading of where the phone is.
  final Future<SafetyScoreSnapshot?> Function() score;

  /// Opens an app screen; [extra] goes to the screen (a tour's place).
  final Future<void> Function(String route, {Object? extra}) open;

  /// The app route of a screen name ("trip", "guide"), see [screenRoute].
  final Future<String?> Function(String screen, {String? city}) route;

  /// The way to a point on our own map.
  final Future<bool> Function(double lat, double lng, String name) routeTo;

  /// Sets a reminder; with no [when], the traveller picks the time first. False when nothing was set.
  final Future<bool> Function(DateTime? when, String note) remind;

  static Future<List<String>> _searchGuide(String query) async {
    if (await askGuides(query, const ToolHost(), most: 6) case final found?) return found.notes.isEmpty ? const [] : [found.forModel(1400)];
    final city = (await CityContext.instance.current()).city;
    final hits = await CityGuidesService.instance.search(
      query,
      topK: 3,
      preferCity: city,
    );
    return [
      for (final h in hits)
        h.text.length > 420 ? '${h.text.substring(0, 420)}...' : h.text,
    ];
  }

  static Future<String?> _currentCity() async => (await CityContext.instance.current()).townNow();

  static Future<bool> _dial(String number) =>
      launchUrl(Uri(scheme: 'tel', path: number));

  static Future<bool> _openMap(String destination) async {
    WayOnMap.show(null, destination, mode: 'WALK');
    return true;
  }

  static Future<bool> _searchMap(String query) => searchGoogleMaps(query);

  static Future<bool> _shareLocation() async {
    final at = await AppLocation.current(LocationNeed.approximate, maxAge: const Duration(minutes: 2));
    if (at == null) return false;
    final rough = (at.accuracyM ?? 0) > 150;
    await SharePlus.instance.share(
      ShareParams(text: shareText(lat: at.lat, lon: at.lon, accuracyM: at.accuracyM ?? 0, approximate: rough)),
    );
    return true;
  }

  static Future<TripView?> _trip() => TripApi.instance.kept();

  static Future<LatLng?> _position() async {
    final at = (await CityContext.instance.current(refresh: true)).at;
    // Where they were hours ago is not near them.
    if (at == null || DateTime.now().millisecondsSinceEpoch - at.atMs > const Duration(hours: 1).inMilliseconds) return null;
    return (lat: at.lat, lng: at.lon);
  }

  static Future<LatLng?> _exact() async {
    final fix = LocationService.instance.lastFix.value;
    if (fix == null || fix.accuracyM > 150 || DateTime.now().difference(fix.at) > const Duration(minutes: 10)) return null;
    return (lat: fix.lat, lng: fix.lon);
  }

  static Future<List<CityPack>> _packs() => CityPacks.instance.onPhone();

  static Future<Tour?> _tour(int placeId, PackPlace? pack) =>
      Tours.instance.onPhone(placeId, pack: pack);

  static Future<List<Contact>> _contacts() async =>
      (await UserContextService.instance.load()).contacts;

  static Future<SafetyScoreSnapshot?> _score() => SaarthiCore.getScore();

  static Future<void> _open(String route, {Object? extra}) async {
    final context = rootNavigatorKey.currentContext;
    if (context == null) return;
    if (Routes.tabs.contains(route)) {
      context.go(
        route,
      ); // a tab: switch to it rather than stacking a second copy
    } else {
      await context.push(route, extra: extra);
    }
  }

  static Future<String?> _route(String screen, {String? city}) =>
      screenRoute(screen, city: city);

  static Future<bool> _routeTo(double lat, double lng, String name) async {
    WayOnMap.show(null, name, lat: lat, lng: lng);
    return true;
  }

  static Future<bool> _remind(DateTime? when, String note) async {
    final context = rootNavigatorKey.currentContext;
    if (when == null) {
      if (context == null) return false;
      final now = DateTime.now();
      final picked = await showTimePicker(
        context: context,
        initialTime: TimeOfDay.fromDateTime(now.add(const Duration(hours: 1))),
        helpText: 'Remind me at',
      );
      if (picked == null) return false;
      when = DateTime(now.year, now.month, now.day, picked.hour, picked.minute);
      if (!when.isAfter(now)) when = when.add(const Duration(days: 1));
    }
    await scheduleReminder(when, note);
    final messenger = rootNavigatorKey.currentContext == null
        ? null
        : ScaffoldMessenger.maybeOf(rootNavigatorKey.currentContext!);
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          'Reminder set for ${reminderWords(when, DateTime.now())}',
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
    return true;
  }

  static Future<String?> _tripNotes() async =>
      (await UserContextService.instance.load()).notes(
        includeContacts: false,
        maxChars: 600,
      );
}

/// What one tool run gives back: what the model is told, and a card for the traveller when the tool
/// offers an action.
class ToolOutcome {
  const ToolOutcome(this.result, [this._card]) : _cards = null;

  const ToolOutcome.cards(this.result, List<ToolCard> cards)
    : _card = null,
      _cards = cards;

  final Map<String, dynamic> result;
  final ToolCard? _card;
  final List<ToolCard>? _cards;

  List<ToolCard> get cards => _cards ?? [?_card];

  ToolCard? get card => cards.firstOrNull;

  bool get failed => result.containsKey('error');
}

const _weekdays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];
const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

/// The tools Saarthi's own model may call, how they are described to it, how they run, and what the
/// traveller reads while they do. Actions never run by themselves: a tool that would open the dialer,
/// the maps app or the share sheet gives the traveller a card with a button, and only their tap does it.
class AssistantTools {
  const AssistantTools([this.host = const ToolHost()]);

  final ToolHost host;

  static const _searchCityGuide = Tool(
    name: 'search_city_guide',
    description:
        'Look up facts about places, food, transport, scams or safety in the downloaded city guide.',
    parameters: {
      'type': 'object',
      'properties': {
        'query': {
          'type': 'string',
          'description': 'What to look up, in a few words',
        },
      },
      'required': ['query'],
    },
  );
  static const _currentCity = Tool(
    name: 'get_current_city',
    description: 'The city the traveller is in or near right now.',
    parameters: {'type': 'object', 'properties': {}},
  );
  static const _dateTime = Tool(
    name: 'get_date_time',
    description:
        'The current local date, weekday and time (for opening hours, planning the day).',
    parameters: {'type': 'object', 'properties': {}},
  );
  static const _myTrip = Tool(
    name: 'get_my_trip',
    description:
        'The traveller\'s trip plan: trains, buses, flights, drives, stays and visits with times, and what comes next.',
    parameters: {'type': 'object', 'properties': {}},
  );
  static const _placesNearby = Tool(
    name: 'search_places_nearby',
    description:
        'Find places near the traveller (food, hotel, shops, sights) in the maps app.',
    parameters: {
      'type': 'object',
      'properties': {
        'query': {
          'type': 'string',
          'description': 'What to find, e.g. "vegetarian restaurant"',
        },
      },
      'required': ['query'],
    },
  );
  static const _directions = Tool(
    name: 'open_directions',
    description: 'Walking directions to a place in the maps app.',
    parameters: {
      'type': 'object',
      'properties': {
        'destination': {
          'type': 'string',
          'description': 'The place name or address',
        },
      },
      'required': ['destination'],
    },
  );
  static const _shareLocation = Tool(
    name: 'share_my_location',
    description:
        'Offer to share a map link of where the traveller is with a friend or family.',
    parameters: {'type': 'object', 'properties': {}},
  );
  static const _callEmergency = Tool(
    name: 'call_emergency_number',
    description:
        'Offer an Indian emergency number on the phone dialer. Use only when the traveller asks to call.',
    parameters: {
      'type': 'object',
      'properties': {
        'number': {
          'type': 'string',
          'enum': ['112', '100', '101', '102', '108', '1091', '1363'],
          'description':
              '112 all services, 100 police, 101 fire, 102/108 ambulance, 1091 women, 1363 tourist helpline',
        },
      },
      'required': ['number'],
    },
  );
  static const _findHelp = Tool(
    name: 'find_help_nearby',
    description:
        'The nearest hospital, police station, pharmacy, ATM, toilets, fuel, tourist office or station from the city guide on the phone, with distance and phone. Works offline.',
    parameters: {
      'type': 'object',
      'properties': {
        'kind': {
          'type': 'string',
          'enum': [
            'hospital',
            'police',
            'pharmacy',
            'atm',
            'toilets',
            'fuel',
            'information',
            'transport',
          ],
        },
      },
      'required': ['kind'],
    },
  );
  static const _guideMe = Tool(
    name: 'guide_me',
    description:
        'Be the traveller\'s guide at a museum, temple, fort, garden or other sight: the tour outline, or one stop in full. Leave place empty for where they are standing.',
    parameters: {
      'type': 'object',
      'properties': {
        'place': {'type': 'string', 'description': 'The place name'},
        'stop': {
          'type': 'integer',
          'description': 'A stop number, for that stop in full',
        },
      },
    },
  );
  static const _openScreen = Tool(
    name: 'open_app_screen',
    description:
        'Offer a button that opens a screen of this app (trip, adding tickets, safety map, city guide, SOS, mesh, medical card, contacts, settings, walk_me_home: a check-in timer that tells their group only if they do not answer, ride_check: share the number plate of a cab or auto with their group, help: helplines, the nearest hospital or police, and what to do when a passport, phone or wallet is lost, after a scam, an injury or an accident).',
    parameters: {
      'type': 'object',
      'properties': {
        'screen': {
          'type': 'string',
          'enum': [
            'walk_me_home',
            'ride_check',
            'help',
            'trip',
            'trip_import',
            'map',
            'guide',
            'arrival',
            'guides',
            'sos',
            'share_location',
            'mesh',
            'medical',
            'emergency_profile',
            'groups',
            'offline_models',
            'safety_settings',
            'permissions',
            'settings',
            'home',
          ],
        },
      },
      'required': ['screen'],
    },
  );
  static const _callContact = Tool(
    name: 'call_my_contact',
    description:
        'Offer a Call button for one of the traveller\'s emergency contacts. Use only when they ask to call someone.',
    parameters: {
      'type': 'object',
      'properties': {
        'who': {
          'type': 'string',
          'description': 'A name or relation like "mom", or empty for all',
        },
      },
    },
  );
  static const _reminder = Tool(
    name: 'set_reminder',
    description:
        'Offer a reminder at a time (works offline). The traveller taps to set it.',
    parameters: {
      'type': 'object',
      'properties': {
        'note': {'type': 'string', 'description': 'What to remind about'},
        'day': {
          'type': 'string',
          'description': 'tomorrow, a weekday or a date; leave it out for today',
        },
        'time': {'type': 'string', 'description': '24-hour time like 17:30'},
        'minutes': {'type': 'integer', 'description': 'Or minutes from now'},
      },
      'required': ['note'],
    },
  );
  static const _safetyHere = Tool(
    name: 'safety_here',
    description:
        'The safety reading for where the traveller is now: a score out of 100 and the reasons.',
    parameters: {'type': 'object', 'properties': {}},
  );

  /// Every tool, for a model with room for all of them.
  static const specs = [
    _searchCityGuide,
    _currentCity,
    _dateTime,
    _myTrip,
    _placesNearby,
    _directions,
    _shareLocation,
    _callEmergency,
    _findHelp,
    _guideMe,
    _openScreen,
    _callContact,
    _reminder,
    _safetyHere,
  ];

  /// Questions that call for each group of tools. A small model chooses well among a handful of tools
  /// and badly among fourteen, so each turn offers the few the question needs.
  static final _wants = <(RegExp, List<Tool>)>[
    (
      RegExp(
        r'hospital|doctor|clinic|police|thana|pharmac|chemist|medic|atm|cash|toilet|washroom|restroom|fuel|petrol|diesel|help|injur|sick|hurt|bleed|accident|lost|stolen|robbed|theft|emergency|ambulance|nearest|passport|scam|cheat|fraud|harass|follow(ed|ing) me|helpline',
      ),
      [_findHelp, _callEmergency, _shareLocation, _openScreen],
    ),
    (
      RegExp(
        r'\btrip\b|plan|itinerar|train|\bbus\b|flight|ticket|pnr|booking|hotel|stay|check.?in|tomorrow|today|tonight|next|schedule|when do|leave|depart|arriv|reach',
      ),
      [_myTrip],
    ),
    (
      RegExp(
        r'tour|guide me|show me around|museum|temple|church|mosque|dargah|fort|palace|monument|heritage|garden|ruins|what is this place|history|tell me about|\bstop \d|next stop|what can i see',
      ),
      [_guideMe],
    ),
    (
      RegExp(r'remind|reminder|alarm|wake me|forget|in \d+ (min|hour)'),
      [_reminder],
    ),
    (
      RegExp(
        r'\b(call|phone|ring|tell|inform|message)\b.*\b(my|mom|mum|mother|dad|father|wife|husband|brother|sister|friend|family|home)\b|contacts?\b',
      ),
      [_callContact],
    ),
    (
      RegExp(
        r'\bopen\b|\bshow me\b|go to|settings?|screen|\bpage\b|\bsos\b|mesh|\bmap\b|import|add (my |a )?(ticket|booking|plan)|medical|share (my )?location|offline model|walk(ing)? (me )?(back|home)|check on me|check.?in timer|going back (alone|late)|get(ting)? home|\b(cab|taxi|auto|rickshaw|uber|ola|rapido)\b|number plate',
      ),
      [_openScreen],
    ),
    (
      RegExp(r'\bsafe|unsafe|danger|risk|scam|\bnight\b|alone|score'),
      [_safetyHere],
    ),
    (
      RegExp(
        r'where|find|near|around|direction|route|way to|how (do i|to|can i) (get|reach|go)|take me|eat|food|restaurant|cafe|dhaba|shop|buy|market',
      ),
      [_placesNearby, _directions, _currentCity],
    ),
    (RegExp(r'\btime\b|\bdate\b|\bday\b|open now|closing|hours'), [_dateTime]),
  ];

  /// What our own Reader calls the question (features/ai/reader): the words above know English only.
  static const _asked = <String, List<Tool>>{
    'near': [_findHelp, _placesNearby, _directions],
    'way': [_directions, _placesNearby],
    'trip': [_myTrip],
    'plan': [_myTrip],
    'safety': [_safetyHere],
    'trouble': [_findHelp, _callEmergency, _shareLocation],
    'app': [_openScreen],
    'do': [_reminder, _openScreen, _callContact],
  };

  /// The tools to offer for [text] (the question, with the previous one for a follow-up). [compact] is
  /// for a model with a small context window. [asked]: what the Reader is sure is asked.
  static List<Tool> pick(String text, {bool compact = false, String? asked}) {
    final t = text.toLowerCase();
    final out = <Tool>[_searchCityGuide, ...?_asked[asked]];
    var matched = out.length > 1;
    for (final (re, tools) in _wants) {
      if (!re.hasMatch(t)) continue;
      matched = true;
      for (final tool in tools) {
        if (!out.contains(tool)) out.add(tool);
      }
    }
    if (!matched) out.addAll([_myTrip, _placesNearby, _guideMe, _safetyHere]);
    if (!out.contains(_dateTime)) out.add(_dateTime);
    final cap = compact ? 5 : 8;
    return out.length > cap ? out.sublist(0, cap) : out;
  }

  /// What the traveller reads while [name] runs, and once it is done.
  static (String running, String done) labels(
    String name,
    Map<String, dynamic> args,
  ) => switch (name) {
    'search_city_guide' => (
      'Looking up the city guide',
      'Looked up the city guide',
    ),
    'get_current_city' => ('Checking where you are', 'Checked where you are'),
    'get_date_time' => ('Checking the time', 'Checked the time'),
    'get_my_trip' => ('Reading your trip', 'Read your trip'),
    'search_places_nearby' => (
      'Searching for ${args['query']} nearby',
      'Found a map search for ${args['query']}',
    ),
    'open_directions' => (
      'Preparing directions to ${args['destination']}',
      'Directions to ${args['destination']} are ready',
    ),
    'share_my_location' => (
      'Preparing your location',
      'Your location is ready to share',
    ),
    'call_emergency_number' => (
      'Preparing the call to ${args['number']}',
      'The call to ${args['number']} is ready',
    ),
    'find_help_nearby' => (
      'Finding the nearest ${(helpKinds[args['kind']] ?? 'help').toLowerCase()}',
      'Found the nearest ${(helpKinds[args['kind']] ?? 'help').toLowerCase()}',
    ),
    'guide_me' => ('Opening your guide', 'Your guide is ready'),
    'open_app_screen' => (
      'Finding ${screenWords('${args['screen']}').$1}',
      '${screenWords('${args['screen']}').$1} is a tap away',
    ),
    'call_my_contact' => (
      'Finding your contact',
      'Your contact is ready to call',
    ),
    'set_reminder' => ('Preparing a reminder', 'Your reminder is ready'),
    'safety_here' => ('Checking safety here', 'Checked safety here'),
    _ => ('Working', 'Done'),
  };

  /// Runs [call]. An unknown tool or bad arguments come back as an error the model can recover from;
  /// they never throw.
  Future<ToolOutcome> execute(FunctionCallResponse call) async {
    final args = call.args;
    String text(String key) => '${args[key] ?? ''}'.trim();
    try {
      switch (call.name) {
        case 'search_city_guide':
          final query = text('query');
          if (query.isEmpty)
            return const ToolOutcome({'error': 'query is empty'});
          final hits = await host.searchGuide(query);
          return ToolOutcome(
            hits.isEmpty
                ? {'result': 'The guide has nothing about that.'}
                : {'passages': hits},
          );
        case 'get_current_city':
          final city = await host.currentCity();
          return ToolOutcome(
            city == null
                ? {'result': 'The location is not known yet.'}
                : {'city': city},
          );
        case 'get_date_time':
          final t = host.now();
          final hh = t.hour.toString().padLeft(2, '0');
          final mm = t.minute.toString().padLeft(2, '0');
          return ToolOutcome({
            'now':
                '${_weekdays[t.weekday - 1]}, ${t.day} ${_months[t.month - 1]} ${t.year}, $hh:$mm',
          });
        case 'get_my_trip':
          final view = await host.trip();
          final notes = await host.tripNotes();
          if (view == null || view.plan.items.isEmpty) {
            return ToolOutcome(
              notes == null || notes.isEmpty
                  ? {
                      'result':
                          'The traveller has no trip plan on the phone. A card to add tickets or plans is shown.',
                    }
                  : {'notes': notes},
              ToolCard(
                icon: Iconsax.ticket,
                title: 'Add your trip',
                subtitle: 'Tickets, photos, notes or a voice note',
                actionLabel: 'Add',
                action: () => host.open(Routes.tripImport),
              ),
            );
          }
          final now = host.now();
          final out = tripForModel(view, now);
          final next = tripNext(view.plan, now);
          return ToolOutcome(
            {...out, if (notes != null && notes.isNotEmpty) 'notes': notes},
            ToolCard(
              icon: next?.item.icon ?? Iconsax.routing_2,
              title: next == null
                  ? (view.plan.title ?? 'Your trip')
                  : next.item.label,
              subtitle: next == null
                  ? '${tripAhead(view.plan, now).length} plans ahead'
                  : 'Next, ${next.when}',
              actionLabel: 'Open trip',
              action: () => host.open(Routes.trip),
            ),
          );
        case 'search_places_nearby':
          final query = text('query');
          if (query.isEmpty)
            return const ToolOutcome({'error': 'query is empty'});
          return ToolOutcome(
            {
              'result':
                  'A card to open the map search for "$query" is shown. The traveller taps it.',
            },
            ToolCard(
              icon: Iconsax.location,
              title: query[0].toUpperCase() + query.substring(1),
              subtitle: 'Near you, in the maps app',
              actionLabel: 'Open map',
              action: () async {
                await host.searchMap(query);
              },
            ),
          );
        case 'open_directions':
          final destination = text('destination');
          if (destination.isEmpty)
            return const ToolOutcome({'error': 'destination is empty'});
          return ToolOutcome(
            {
              'result':
                  'A card to open walking directions to $destination is shown. The traveller taps it.',
            },
            ToolCard(
              icon: Iconsax.routing_2,
              title: destination,
              subtitle: 'Walking directions',
              actionLabel: 'Start',
              action: () async {
                await host.openMap(destination);
              },
            ),
          );
        case 'share_my_location':
          return ToolOutcome(
            const {
              'result':
                  'A card to share the traveller\'s location is shown. The traveller taps it.',
            },
            ToolCard(
              icon: Iconsax.share,
              title: 'Share where you are',
              subtitle: 'A map link, sent through the app you choose',
              actionLabel: 'Share',
              action: () async {
                await host.shareLocation();
              },
            ),
          );
        case 'call_emergency_number':
          final number = text('number');
          final who = emergencyNumbers[number];
          if (who == null)
            return ToolOutcome({
              'error': '$number is not an emergency number I may offer',
            });
          return ToolOutcome(
            {
              'result':
                  'A card with a Call button for $number ($who) is shown. The traveller presses it.',
            },
            ToolCard(
              icon: Iconsax.call,
              title: 'Call $number',
              subtitle: who,
              actionLabel: 'Call',
              action: () async {
                await host.dial(number);
              },
              urgent: true,
            ),
          );
        case 'find_help_nearby':
          final kind = text('kind');
          final label = helpKinds[kind];
          if (label == null) {
            return ToolOutcome({
              'error': 'kind must be one of ${helpKinds.keys.join(', ')}',
            });
          }
          final at = await host.position();
          final city = await host.currentCity();
          final found = helpNear(await host.packs(), kind, at: at, city: city);
          if (found.isEmpty) {
            return ToolOutcome(
              {
                'result':
                    'No ${label.toLowerCase()} is in the city guides on this phone for where the traveller is. A card to search the maps app is shown.',
              },
              ToolCard(
                icon: Iconsax.location,
                title: '$label near you',
                subtitle: 'Search in the maps app',
                actionLabel: 'Open map',
                action: () async {
                  await host.searchMap(label.toLowerCase());
                },
              ),
            );
          }
          return ToolOutcome.cards(
            {
              'nearest': [for (final h in found) helpLine(h)],
              if (at == null)
                'note': 'Distances are unknown: the phone has no position yet.',
              'result':
                  'Cards with directions (and Call when there is a phone number) are shown.',
            },
            [
              for (final h in found.take(2))
                ToolCard(
                  icon: _helpIcon(h.s.category),
                  title: h.s.name,
                  subtitle: [
                    if (h.km != null) formatKm(h.km!),
                    if (h.s.open24h) 'Open 24 hours',
                    if (h.s.emergency == 'yes') 'Emergency ward',
                    if (h.km == null) h.city,
                  ].join(' · '),
                  actionLabel: 'Go',
                  action: () async {
                    await host.routeTo(h.s.lat, h.s.lng, h.s.name);
                  },
                  second: h.s.dial == null
                      ? null
                      : (
                          icon: Iconsax.call,
                          label: 'Call ${h.s.name}',
                          run: () async {
                            await host.dial(h.s.dial!);
                          },
                        ),
                ),
            ],
          );
        case 'guide_me':
          final name = text('place');
          final stop = int.tryParse(text('stop'));
          final packs = await host.packs();
          final at = await host.position();
          final city = await host.currentCity();
          final g = guidePlace(packs, name: name, at: at, city: city);
          if (g == null) {
            final near = at == null
                ? const <GuidePlace>[]
                : guidePlacesNear(packs, at);
            return ToolOutcome({
              'result': name.isEmpty
                  ? 'The traveller is not at a sight Saarthi can guide them through. Ask which place.'
                  : '$name is not in the city guides on this phone.',
              if (near.isNotEmpty)
                'sights_nearby': [
                  for (final n in near)
                    '${n.place.name} (${n.place.categoryLabel}, ${formatKm(n.km!)})',
                ],
            });
          }
          final place = g.place;
          final tour = await host.tour(place.id, place);
          void start() => unawaitedOpen(
            host,
            Routes.tour(place.id),
            extra: (place: place, city: g.pack.name, cityId: g.pack.id),
          );
          if (tour == null) {
            return ToolOutcome(
              {
                'place': place.name,
                'city': g.pack.name,
                if (place.about case final a? when a.isNotEmpty) 'about': a,
                'result':
                    'No tour of this place is on the phone yet. Tell what the guide says above, and that the tour button prepares a full tour once the phone has signal.',
              },
              ToolCard(
                icon: Iconsax.headphone,
                title: place.name,
                subtitle: 'Guided tour, ready with signal',
                actionLabel: 'Prepare',
                action: () async => start(),
              ),
            );
          }
          final n = tour.stops.length;
          return ToolOutcome(
            {
              ...tourForModel(tour, place.name, stop: stop),
              'result':
                  'A card to start the audio tour is shown. Speak as the traveller\'s guide, warmly and briefly, from what is above.',
            },
            ToolCard(
              icon: Iconsax.headphone,
              title: place.name,
              subtitle: [
                '$n stops',
                ?tour.timeNeeded,
                'works offline',
              ].join(' · '),
              actionLabel: 'Start tour',
              action: () async => start(),
            ),
          );
        case 'open_app_screen':
          final screen = text('screen');
          final route = await host.route(
            screen,
            city: await host.currentCity(),
          );
          if (route == null) {
            return ToolOutcome({'error': 'There is no screen called $screen'});
          }
          final (title, line) = screenWords(screen);
          return ToolOutcome(
            {
              'result':
                  'A button that opens $title is shown. The traveller taps it.',
            },
            ToolCard(
              icon: _screenIcon(screen),
              title: title,
              subtitle: line,
              actionLabel: 'Open',
              action: () => host.open(route),
            ),
          );
        case 'call_my_contact':
          final all = await host.contacts();
          if (all.isEmpty) {
            return ToolOutcome(
              const {
                'result':
                    'The traveller has no emergency contacts saved. A card to add them is shown.',
              },
              ToolCard(
                icon: Iconsax.profile_add,
                title: 'Add emergency contacts',
                subtitle: 'Saarthi alerts them in an SOS',
                actionLabel: 'Add',
                action: () => host.open(Routes.settingsEmergencyProfile),
              ),
            );
          }
          final who = text('who');
          final hits = matchContacts(all, who);
          final shown = (hits.isEmpty ? all : hits).take(3).toList();
          return ToolOutcome.cards(
            {
              if (hits.isEmpty && who.isNotEmpty)
                'note': 'No contact matches "$who"; all contacts are shown.',
              'contacts': [
                for (final c in shown)
                  c.relationship.isEmpty
                      ? c.name
                      : '${c.name} (${c.relationship})',
              ],
              'result': 'Call buttons are shown. The traveller taps one.',
            },
            [
              for (final c in shown)
                ToolCard(
                  icon: Iconsax.call,
                  title: c.name,
                  subtitle: [
                    if (c.relationship.isNotEmpty) c.relationship,
                    c.phone,
                  ].join(' · '),
                  actionLabel: 'Call',
                  action: () async {
                    await host.dial(c.phone);
                  },
                ),
            ],
          );
        case 'set_reminder':
          final note = text('note');
          if (note.isEmpty)
            return const ToolOutcome({'error': 'note is empty'});
          final now = host.now();
          final minutes = num.tryParse(text('minutes')), day = text('day');
          final said = day.isEmpty || minutes != null
              ? null
              : whenSaid('$day at ${text('time')}', now)?.at;
          final when = said != null && said.isAfter(now)
              ? said
              : reminderTime(now, time: text('time'), minutes: minutes);
          final words = when == null ? null : reminderWords(when, now);
          return ToolOutcome(
            {
              'result': words == null
                  ? 'A card is shown; the traveller picks the time and taps to set it.'
                  : 'A card to set the reminder for $words is shown. It is set only when the traveller taps it.',
            },
            ToolCard(
              icon: Iconsax.clock,
              title: words == null ? 'Remind me' : 'Remind me $words',
              subtitle: note,
              actionLabel: words == null ? 'Pick time' : 'Set',
              action: () async {
                await host.remind(when, note);
              },
            ),
          );
        case 'safety_here':
          final s = await host.score();
          if (s == null) {
            return const ToolOutcome({
              'result':
                  'There is no safety reading yet. Saarthi reads it once protection is on and the location is known.',
            });
          }
          final age = host.now().difference(
            DateTime.fromMillisecondsSinceEpoch(s.updatedAtMs),
          );
          return ToolOutcome(
            {
              'score': '${s.score} out of 100',
              'level': s.risk,
              if (s.areaName case final a? when a.isNotEmpty) 'area': a,
              if (s.reasons.isNotEmpty) 'reasons': s.reasons.take(3).toList(),
              'read': age.inMinutes < 2
                  ? 'just now'
                  : '${inText(age).substring(3)} ago',
            },
            ToolCard(
              icon: s.score >= 70 ? Iconsax.shield_tick : Iconsax.shield_cross,
              title: 'Safety here: ${s.score} of 100',
              subtitle: [s.risk, ?s.areaName].join(' · '),
              actionLabel: 'Map',
              action: () => host.open(Routes.map),
            ),
          );
      }
    } catch (e) {
      debugPrint('[assistant] tool ${call.name} failed: $e');
      return const ToolOutcome({'error': 'The tool failed'});
    }
    return ToolOutcome({'error': 'Unknown tool ${call.name}'});
  }

  /// [execute] for the model: only what it is told.
  Future<Map<String, dynamic>> run(FunctionCallResponse call) async =>
      (await execute(call)).result;

  /// [execute] with the step (and card) shown to the traveller, and what the model is told.
  Future<Map<String, dynamic>> runShown(FunctionCallResponse call) async {
    final (running, done) = labels(call.name, call.args);
    final step = ToolActivity.instance.start(running);
    final outcome = await execute(call);
    step
      ..done = true
      ..failed = outcome.failed
      ..label = outcome.failed ? '$running failed' : done
      ..cards = outcome.cards;
    ToolActivity.instance.touch();
    return outcome.result;
  }
}

/// Opens [route] without waiting for the screen to close.
void unawaitedOpen(ToolHost host, String route, {Object? extra}) {
  host.open(route, extra: extra).ignore();
}

IconData _helpIcon(String category) => switch (category) {
  'hospital' || 'clinic' => Iconsax.hospital,
  'police' => Iconsax.shield_security,
  'pharmacy' => Iconsax.health,
  'atm' => Iconsax.card,
  'fuel' => Iconsax.gas_station,
  'transport' => Iconsax.bus,
  'information' => Iconsax.info_circle,
  _ => Iconsax.location,
};

IconData _screenIcon(String screen) => switch (screen) {
  'walk_me_home' => Iconsax.shield_tick,
  'ride_check' => Iconsax.car,
  'help' => Iconsax.health,
  'trip' => Iconsax.routing_2,
  'trip_import' => Iconsax.ticket,
  'map' => Iconsax.map,
  'guide' || 'guides' => Iconsax.book_1,
  'arrival' => Iconsax.flag,
  'sos' => Iconsax.danger,
  'share_location' => Iconsax.location_tick,
  'mesh' => Iconsax.bluetooth,
  'medical' => Iconsax.health,
  'emergency_profile' => Iconsax.profile_2user,
  'groups' => Iconsax.people,
  'offline_models' => Iconsax.cpu,
  'safety_settings' => Iconsax.shield,
  'permissions' => Iconsax.lock,
  'home' => Iconsax.home,
  _ => Iconsax.setting_2,
};
