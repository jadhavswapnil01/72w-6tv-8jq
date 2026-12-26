import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:saarthi_core/saarthi_core.dart' show LocationEstimate;

import 'assistant_language.dart';
import 'assistant_privacy.dart';
import 'assistant_router.dart';
import 'online_assistant.dart' show positionMaxAge;

/// The cards this app version draws. The server sends only these (`can_render`); anything else
/// arrives as its plain-text `fallback`.
const chatCardTypes = {
  'did',
  'profile_change',
  'place_card',
  'place_list',
  'map_preview',
  'safety_brief',
  'weather_strip',
  'day_timeline',
  'best_plans',
  // A story, post or film out of their own photos, made on the phone.
  'make_media',
  // ... with its map and a tap that puts it into the trip: no map beside it, no words that say it all again.
  'plan',
  'checklist',
  'phrase_card',
  'source_list',
  'trip_change',
  'tour_card',
  'fare_check',
  'route_compare',
  'price_check',
  'ask',
  // A list of places all over a town says so here, and is not called close (older versions get it as text).
  'around',
};

/// What the app does by itself when the traveller asks Saarthi for it, shown with Undo (`did` cards).
const chatCanDo = ['place_reminder', 'reminder'];

/// The same question again from the buttons under an answer.
enum AnswerWant { shorter, more, further }

/// How long an answer can be, shortest first (the server's words; a plan is as long as the plan is).
const answerDepths = ['line', 'short', 'normal', 'detailed'];

/// Whether an answer of [depth] can still be said in fewer words, or tell more.
bool canShorten(String? depth) => depth == 'normal' || depth == 'detailed' || depth == 'plan';

/// What the guide on the phone says stands there in its own words. Below it the phone's model can write an answer from it ([fromGuide]), the
/// guide itself has more to say ([guideGoesOn]), or both.
/// Where no guide speaks of it, the model can still say what it was taught ([guideKnowsNot]).
const fromGuide = 'guide', guideGoesOn = 'guide-more', guideBoth = 'guide-both', guideKnowsNot = 'guide-none';
bool isOfGuide(String? depth) => depth == fromGuide || depth == guideGoesOn || depth == guideBoth || depth == guideKnowsNot;
String? ofGuide({required bool model, required bool further}) => model ? (further ? guideBoth : fromGuide) : (further ? guideGoesOn : null);

/// The phone could only say that it has no answer here. Nothing to come back to, and nothing a model could add.
const noAnswer = 'none';
bool isNoAnswer(String? depth) => depth == noAnswer || depth == guideKnowsNot;

/// The phone's model wrote it from what it was taught, with nothing of a guide under it.
const byModel = 'model';
bool canSayMore(String? depth) => isOfGuide(depth) || depth == 'line' || depth == 'short' || depth == 'normal';

/// A button Saarthi offers under an answer. Nothing happens until the traveller taps it, and every
/// kind except opening the map asks first ([confirm]).
@immutable
class ChatAction {
  const ChatAction({
    required this.id,
    required this.kind,
    required this.label,
    this.params = const {},
    this.confirm = true,
  });

  factory ChatAction.fromJson(Map<String, Object?> j) => ChatAction(
    id: '${j['id'] ?? ''}',
    kind: '${j['kind'] ?? ''}',
    label: '${j['label'] ?? ''}',
    params: (j['params'] as Map?)?.cast<String, Object?>() ?? const {},
    confirm: j['confirm'] != false,
  );

  final String id;

  /// call, open_map, add_to_trip, reminder, share_location, show_sos.
  final String kind;
  final String label;
  final Map<String, Object?> params;
  final bool confirm;

  /// It does the very same thing, whoever offered it.
  bool same(ChatAction a) => kind == a.kind && param('number') == a.param('number');

  String? param(String key) {
    final v = params[key];
    return v == null || '$v'.trim().isEmpty ? null : '$v'.trim();
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind,
    'label': label,
    'params': params,
    'confirm': confirm,
  };
}

/// What arrives with one online answer besides its text: cards, buttons and follow-up
/// suggestions. The screen listens and copies them onto the answer as they come.
/// What stands under a message of somebody in danger, before anything else.
const urgentButtons = [
  ChatAction(id: 'sos', kind: 'show_sos', label: 'Open SOS', confirm: false),
  ChatAction(id: 'call-112', kind: 'call', label: 'Call 112', params: {'number': '112'}),
];

class RichTurn extends ChangeNotifier {
  RichTurn({this.conversationId});

  /// Sent to the server so it keeps this conversation's turns together (the phone's own id).
  final String? conversationId;

  final List<Map<String, Object?>> cards = [];
  final List<ChatAction> actions = [];
  List<String> suggestions = const [];

  /// True once the answer came from Saarthi chat v2 (the server with tools and cards).
  bool v2 = false;

  /// How long the server made this answer (one of [answerDepths], or "plan"), once it is complete.
  String? depth;

  /// How the server got to this answer: goes along with a thumb.
  String? flow;

  void addCard(Map<String, Object?> card) {
    final id = card['id'];
    if (id != null && cards.any((c) => c['id'] == id)) return;
    cards.add(card);
    notifyListeners();
  }

  void addAction(ChatAction a) {
    if (actions.any((x) => x.id == a.id && x.kind == a.kind || urgentButtons.any(x.same) && x.same(a))) return;
    actions.add(a);
    notifyListeners();
  }

  void setSuggestions(List<String> s) {
    suggestions = s;
    notifyListeners();
  }
}

/// Past-tense step labels for the server's tools ([ToolStep] shows present tense while running).
const chatToolDone = {
  'search_guide': 'Read the city guide',
  'place_info': 'Looked up the place',
  'nearby': 'Found places nearby',
  'safety_check': 'Checked safety',
  'weather': 'Checked the weather',
  'web_search': 'Searched the web',
  'plan_day': 'Planned the day',
  'checklist': 'Made a checklist',
  'phrase_card': 'Wrote it out',
  'remember': 'Noted that for later',
  'forget': 'Forgot that',
  'trip_read': 'Read your trip',
  'trip_change': 'Prepared the change',
  'profile_change': 'Prepared the change',
  'start_tour': 'Prepared your tour',
  'fare_check': 'Checked the fare',
  'price_check': 'Checked the prices',
  'safe_route': 'Found the safest way',
};

/// Tools that are plumbing, not something the traveller needs to see as a step.
const chatToolHidden = {'app_action', 'ask_user'};

int _age(DateTime now, DateTime at) => math.max(0, now.difference(at).inSeconds);

/// The body of `POST /v2/chat/stream`, built from only what [share] allows (the same rules as
/// [chatRequest]): no location unless shared, rounded as chosen; health and trip only when shared;
/// the message and history scrubbed of phone numbers, emails and ID numbers.
Map<String, Object?> chatV2Request({
  required String message,
  String? conversationId,
  ShareDecision share = ShareDecision.none,
  LocationEstimate? at,
  String? city,
  DateTime? citySeenAt,
  List<Map<String, Object?>> trip = const [],
  List<String> health = const [],
  List<HistoryTurn> history = const [],
  AssistantLanguage? replyLanguage,
  Map<String, Object?>? phone,
  double length = 0,
  bool live = false,
  bool canLocate = false,
  DateTime? now,
}) {
  final t = now ?? DateTime.now();
  final fresh =
      at != null &&
      t.difference(DateTime.fromMillisecondsSinceEpoch(at.atMs)) <=
          positionMaxAge;
  final clean = redact(message);
  final pos = at != null && fresh && share.location != LocationDetail.city
      ? roundedPosition(at.lat, at.lon, share.location)
      : null;
  final recent = history.length > 12
      ? history.sublist(history.length - 12)
      : history;
  return {
    'message': clean.length > 2000 ? clean.substring(0, 2000) : clean,
    'conversation_id': ?conversationId,
    if (share.location != LocationDetail.none && pos != null)
      'location': {
        'lat': pos.lat,
        'lng': pos.lon,
        // Rounding the point costs accuracy too: the larger of the two is the truth.
        'accuracy_m': math.max(at!.accuracyM.round(), share.location == LocationDetail.approximate ? 1000 : 10),
        'age_s': _age(t, DateTime.fromMillisecondsSinceEpoch(at.atMs)),
      },
    // Ages, not clock times: the phone's clock and the server's need not agree.
    if (share.location != LocationDetail.none && city != null) ...{
      'city': city,
      if (citySeenAt != null) 'city_age_s': _age(t, citySeenAt),
    },
    // The server may ask back where they are (event `where`) instead of taking a guess.
    if (canLocate) 'can_locate': true,
    // Whether this answer may use the trip kept in their account, and change it (always with a preview).
    'use_trip': share.itinerary,
    // Names and dates only: the stops' coordinates stay on the phone.
    if (share.itinerary && trip.isNotEmpty)
      'trip': [
        for (final s in trip.take(10))
          {
            'name': s['name'],
            if (s['start'] != null) 'start': '${s['start']}'.split('T').first,
            if (s['end'] != null) 'end': '${s['end']}'.split('T').first,
          },
      ],
    if (share.health && health.isNotEmpty) 'health': health.take(10).toList(),
    'history': [
      for (final h in recent)
        {
          'role': h.user ? 'user' : 'assistant',
          'content': () {
            final c = redact(h.text);
            return c.length > 1200 ? '${c.substring(0, 1200)}…' : c;
          }(),
        },
    ],
    'language': replyLanguage?.code ?? 'en',
    // With 'replace' the server sends sentences while they are written, and may take them back (think_filter.dart, `takeBack`).
    'can_render': [...chatCardTypes, if (live) 'replace'],
    'can_do': chatCanDo,
    // How long this person likes answers, from what they tapped before.
    if (length != 0) 'length': length.clamp(-1, 1),
    // What is on the phone (guides, the offline assistant, how many contacts), so Saarthi can point to it.
    'phone': ?phone,
  };
}
