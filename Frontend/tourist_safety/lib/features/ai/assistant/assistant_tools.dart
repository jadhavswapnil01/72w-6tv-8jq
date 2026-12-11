import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show IconData;
import 'package:flutter_edge_ai/flutter_edge_ai.dart'
    show FunctionCallResponse, Tool;
import 'package:iconsax/iconsax.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../rag/city_guides_service.dart';
import 'city_context.dart';
import 'user_context.dart';

/// A result the traveller can act on, drawn under the step: "Call 112" with a Call button. Nothing
/// happens until they tap it.
class ToolCard {
  const ToolCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.actionLabel,
    required this.action,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String actionLabel;
  final Future<void> Function() action;
}

/// One thing the assistant did while answering, shown above the answer ("Looked up the city guide").
class ToolStep {
  ToolStep(this.label);

  /// Present tense while it runs, past tense when it is [done].
  String label;
  bool done = false;
  bool failed = false;
  ToolCard? card;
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

  static Future<List<String>> _searchGuide(String query) async {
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

  static Future<String?> _currentCity() async =>
      (await CityContext.instance.current()).city;

  static Future<bool> _dial(String number) =>
      launchUrl(Uri(scheme: 'tel', path: number));

  static Future<bool> _openMap(String destination) => launchUrl(
    Uri.https('www.google.com', '/maps/dir/', {
      'api': '1',
      'destination': destination,
      'travelmode': 'walking',
    }),
    mode: LaunchMode.externalApplication,
  );

  static Future<bool> _searchMap(String query) => launchUrl(
    Uri.https('www.google.com', '/maps/search/', {'api': '1', 'query': query}),
    mode: LaunchMode.externalApplication,
  );

  static Future<bool> _shareLocation() async {
    final at = (await CityContext.instance.current()).at;
    if (at == null) return false;
    await SharePlus.instance.share(
      ShareParams(
        text: 'I am here: https://maps.google.com/?q=${at.lat},${at.lon}',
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
  const ToolOutcome(this.result, [this.card]);

  final Map<String, dynamic> result;
  final ToolCard? card;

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

  static const specs = [
    Tool(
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
    ),
    Tool(
      name: 'get_current_city',
      description: 'The city the traveller is in or near right now.',
      parameters: {'type': 'object', 'properties': {}},
    ),
    Tool(
      name: 'get_date_time',
      description:
          'The current local date, weekday and time (for opening hours, planning the day).',
      parameters: {'type': 'object', 'properties': {}},
    ),
    Tool(
      name: 'get_my_trip',
      description:
          'What the traveller told Saarthi about themselves and their trip (kept on the phone).',
      parameters: {'type': 'object', 'properties': {}},
    ),
    Tool(
      name: 'search_places_nearby',
      description:
          'Find places near the traveller (food, ATM, pharmacy, hotel, sights, transport) in the maps app.',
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
    ),
    Tool(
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
    ),
    Tool(
      name: 'share_my_location',
      description:
          'Offer to share a map link of where the traveller is with a friend or family.',
      parameters: {'type': 'object', 'properties': {}},
    ),
    Tool(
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
    ),
  ];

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
    'get_my_trip' => ('Reading your trip notes', 'Read your trip notes'),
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
          final notes = await host.tripNotes();
          return ToolOutcome(
            notes == null || notes.isEmpty
                ? {'result': 'The traveller has not shared trip details.'}
                : {'notes': notes},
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
      ..card = outcome.card;
    ToolActivity.instance.touch();
    return outcome.result;
  }
}
