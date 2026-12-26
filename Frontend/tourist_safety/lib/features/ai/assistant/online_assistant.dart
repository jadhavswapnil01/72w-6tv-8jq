import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:saarthi_core/saarthi_core.dart';

import '../../../services/api_service.dart';
import '../../../services/database_service.dart';
import '../../guide/city_pack.dart';
import '../../me/me_store.dart';
import '../../reminders/did_reminders.dart';
import '../engine/active_model.dart';
import 'assistant_language.dart';
import 'assistant_models.dart' show AssistantMessage;
import 'assistant_prefs.dart';
import 'assistant_privacy.dart';
import 'assistant_router.dart';
import 'assistant_tools.dart';
import 'chat_v2.dart';
import 'city_context.dart';
import 'hand_over.dart';
import 'think_filter.dart' show takeBack;
import 'user_context.dart';

/// A position older than this is not sent: "near me" answers would be wrong.
const positionMaxAge = Duration(hours: 6);

/// Longest gap between two streamed pieces before the answer is treated as stalled.
const _streamIdle = Duration(seconds: 30);

/// Turns of earlier conversation sent with a question, and how much of each.
const _historyTurns = 6;
const _historyChars = 600;

/// The severity sent with each health condition. The app does not record one, and the old code
/// sent "mild" for all of them. Kept so the request still passes the backend's validation; if the
/// backend accepts a neutral value (e.g. "unspecified"), change it here.
const healthSeverity = 'mild';

/// While the backend does not read `context.history`, the last turns also go inside the message
/// itself (within its 1000-character limit) so follow-ups such as "what about at night?" work
/// today. Set to false once the backend uses `context.history`, or the history is seen twice.
const inlineHistory = false;

/// Earlier turns as a short block for the front of the message, within [budget] characters.
String inlineHistoryBlock(List<HistoryTurn> turns, int budget) {
  if (turns.isEmpty || budget < 120) return '';
  final lines = <String>[];
  var used = 0;
  for (final t in turns.reversed) {
    var text = redact(t.text).replaceAll(RegExp(r'\s+'), ' ').trim();
    final limit = t.user ? 160 : 220;
    if (text.length > limit)
      text = '${text.substring(0, limit - 1).trimRight()}…';
    final line = '${t.user ? 'User' : 'Saarthi'}: $text';
    if (used + line.length + 1 > budget) break;
    lines.add(line);
    used += line.length + 1;
  }
  return lines.isEmpty
      ? ''
      : 'Earlier in this chat:\n${lines.reversed.join('\n')}\n';
}

/// The backend's `/api/chatbot/chat` body, built from only what [share] allows.
///
/// * Location: nothing, the city name, a position rounded to ~1 km, or as the phone knows it ([share.location]).
/// * Health conditions and itinerary: only when [share] includes them.
/// * Emergency contacts: never (the server has them already).
/// * The name is not sent: the server knows the signed-in user.
/// * The message and the earlier turns are scrubbed of phone numbers, emails and ID numbers.
Map<String, Object?> chatRequest({
  required String message,
  required String userId,
  ShareDecision share = ShareDecision.none,
  LocationEstimate? at,
  String? city,
  List<Map<String, Object?>> itinerary = const [],
  List<Map<String, Object?>> health = const [],
  List<HistoryTurn> history = const [],
  AssistantLanguage? replyLanguage,
  DateTime? now,
}) {
  final t = now ?? DateTime.now();
  final fresh =
      at != null &&
      t.difference(DateTime.fromMillisecondsSinceEpoch(at.atMs)) <=
          positionMaxAge;
  final clean = redact(message);
  final question = clean.length > 1000 ? clean.substring(0, 1000) : clean;
  final pos = at != null && fresh
      ? roundedPosition(at.lat, at.lon, share.location)
      : null;
  final hasLocation =
      share.location != LocationDetail.none && (pos != null || city != null);
  final recent = history.length > _historyTurns
      ? history.sublist(history.length - _historyTurns)
      : history;
  return {
    'message': () {
      if (!inlineHistory) return question;
      final earlier = inlineHistoryBlock(
        history,
        math.min(560, 1000 - question.length - 30),
      );
      return earlier.isEmpty
          ? question
          : '${earlier}Current question: $question';
    }(),
    'user_profile': {
      'user_id': userId,
      'location': hasLocation
          ? {
              if (pos != null) ...{'latitude': pos.lat, 'longitude': pos.lon},
              'city': ?city,
              'country_code': 'IN',
            }
          : null,
      'itinerary': share.itinerary ? itinerary : const <Map<String, Object?>>[],
      'emergency_contacts': const <Map<String, Object?>>[],
      'health_problems': share.health ? health : const <Map<String, Object?>>[],
      'language_preference': 'ENGLISH',
    },
    'context': <String, Object?>{
      if (recent.isNotEmpty)
        'history': [
          for (final h in recent)
            {
              'role': h.user ? 'user' : 'assistant',
              'content': () {
                final c = redact(h.text);
                return c.length > _historyChars
                    ? '${c.substring(0, _historyChars)}…'
                    : c;
              }(),
            },
        ],
      if (replyLanguage != null && !replyLanguage.isEnglish)
        'reply_language': replyLanguage.code,
      // So the server's logs can show what the phone chose to share with this request.
      'client_shared': share.summary,
    },
  };
}

/// Saarthi chat v2 failed before writing anything; [code] is the server's reason.
class ChatV2Failure implements Exception {
  const ChatV2Failure(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'chat v2 $code: $message';
}

/// The server assistant.
///
/// It asks Saarthi chat v2 (`/v2/chat/stream`: tools, cards and buttons) first, then the older
/// `/api/chatbot/chat/stream` (server-sent events, so words appear as they are written), then
/// `/api/chatbot/chat` (the whole answer at once) when the server has no stream endpoint. A server
/// that answers the stream URL with plain JSON is handled too.
class OnlineAssistant implements OnlineBackend {
  OnlineAssistant({
    ApiService? api,
    DatabaseService? db,
    http.Client Function()? clientFactory,
  }) : _api = api ?? ApiService(),
       _db = db ?? DatabaseService(),
       _newClient = clientFactory ?? http.Client.new;

  final ApiService _api;
  final DatabaseService _db;
  final http.Client Function() _newClient;

  /// Learned once per run: the server answered 404/405/501 to the stream URL.
  static bool _streamUnsupported = false;

  /// Chat v2 is skipped until then after the server said it does not have it (yet).
  static DateTime? _v2OffUntil;

  /// Cards, buttons and suggestions of the answer being written; set by the screen per answer.
  RichTurn? turn;

  /// Whoever shows the answer can put a text in place of what is there ([withPiece]), so it may come while it is written.
  bool live = false;

  /// More fields for chat v2, set by the screen per question: the place being guided (`guide`), photos (`images`),
  /// or the answer to say shorter or go deeper into (`want`). The older assistants do not read them.
  Map<String, Object?> extra = const {};

  /// What the phone answered by itself in this chat since the server's last answer. Set by the screen per question.
  List<(AssistantMessage, AssistantMessage)> aside = const [];

  /// Asks whether this answer may also carry where they are. The server finds out that it takes that where no word of the
  /// question shows it ("I prefer veg", after "dinner near me"). Null as the answer: no. Set by the screen per question;
  /// not set, there is nobody to ask.
  Future<ShareDecision?> Function()? locate;

  /// Only chat v2 can look at a photo or change the answer it gave.
  bool get _onlyV2 => extra.containsKey('image') || extra.containsKey('images') || extra.containsKey('want');

  /// `<server>/v2<path>`.
  Uri _v2(String path) {
    final base = _api.baseUrl
        .replaceFirst(RegExp(r'/api/?$'), '')
        .replaceFirst(RegExp(r'/$'), '');
    return Uri.parse('$base/v2$path');
  }

  /// `<server>/api/chatbot<path>`, whether or not the configured base URL already ends in `/api`.
  Uri _endpoint(String path) {
    final base = _api.baseUrl
        .replaceFirst(RegExp(r'/api/?$'), '')
        .replaceFirst(RegExp(r'/$'), '');
    return Uri.parse('$base/api/chatbot$path');
  }

  /// What is on the phone, for Saarthi to point to: guide cities only when the trip or location is
  /// shared (they say where the traveller goes), the offline assistant, and how many emergency contacts.
  Future<Map<String, Object?>> _phone(String? userId, ShareDecision share) async {
    final out = <String, Object?>{'offline_model': ActiveModel.instance.state.value.entry != null};
    try {
      if (share.itinerary || share.location != LocationDetail.none) {
        out['guides'] = [for (final p in (await CityPacks.instance.onPhone()).take(12)) p.name];
      }
      if (userId != null) out['contacts'] = (await _db.getEmergencyContacts(userId)).length;
    } catch (e) {
      // best effort: the answer works without it
    }
    return out;
  }

  /// Where they are, as exactly as this question needs and [share] allows. "Medical shop near me" listens for the [exact]
  /// place: some 100 m decide which shop is the nearest. That, and what the server [asked] for, is a step they see.
  static Future<Whereabouts> _where(ShareDecision share, {required bool exact, bool asked = false}) async {
    if (share.location == LocationDetail.none) return Whereabouts.unknown;
    final listen = exact && share.location == LocationDetail.precise;
    // A question that needs the position ("near me", "what now") gets a fresh one.
    Future<Whereabouts> look() => listen
        ? CityContext.instance.exact()
        : CityContext.instance.current(refresh: share.location.index >= LocationDetail.approximate.index);
    if (!listen && !asked) return look();
    final step = ToolActivity.instance.start('Finding where you are');
    final where = await look();
    step
      ..done = true
      ..failed = where.at == null
      ..label = where.at == null ? 'Could not tell where you are' : 'Found where you are';
    ToolActivity.instance.touch();
    return where;
  }

  @override
  Stream<String> ask(
    String question, {
    List<HistoryTurn> history = const [],
    ShareDecision share = ShareDecision.none,
    Duration firstByte = const Duration(seconds: 45),
    AssistantLanguage? replyLanguage,
  }) async* {
    final rich = turn, locate = this.locate, answered = aside;
    final handed = answered.isEmpty && !history.any((h) => h.onPhone) ? const HandOver() : await HandOver.load();
    history = handed.history(history);
    final profile = await _db.getUserProfile();
    final userId = profile?.id;
    final nearest = asksForNearest(question);
    var where = await _where(share, exact: nearest);
    final body = jsonEncode(
      chatRequest(
        message: question,
        userId: userId ?? 'anonymous',
        share: share,
        at: where.at,
        city: where.townNow(), // the older assistant takes a town for where they are
        itinerary: userId != null && share.itinerary
            ? _itinerary(await _db.getDestinations(userId))
            : const [],
        health: userId != null && share.health
            ? _health(await _db.getMedicalConditions(userId))
            : const [],
        history: history,
        replyLanguage: replyLanguage,
      ),
    );
    final headers = await _api.getHeaders(includeAuth: true);

    // One client per question: closing it aborts the request when the user stops the answer.
    final client = _newClient();
    var wrote = false;
    try {
      final off = _v2OffUntil;
      var useV2 = off == null || DateTime.now().isAfter(off);
      // The server may say first that it has to know where they are; then it is asked once more, with that.
      var canLocate = rich != null && locate != null && !(nearest && share.location == LocationDetail.precise);
      while (useV2) {
        if (!identical(turn, rich)) return; // stopped while the position was looked for: nothing is sent
        useV2 = false;
        String? missing;
        final v2Body = jsonEncode({
          ...chatV2Request(
            message: question,
            conversationId: rich?.conversationId,
            share: share,
            at: where.at,
            city: where.city,
            citySeenAt: where.citySeenAt,
            trip: userId != null && share.itinerary
                ? await UserContextService.instance.tripStops()
                : const [],
            health: userId != null && share.health
                ? [
                    for (final c in _health(
                      await _db.getMedicalConditions(userId),
                    ))
                      '${c['condition']}',
                  ]
                : const [],
            history: history,
            replyLanguage: replyLanguage,
            phone: await _phone(userId, share),
            length: await AssistantPrefs.instance.answerLength(),
            live: live,
            canLocate: canLocate,
          ),
          if (handed.aside(answered) case final aside when aside.isNotEmpty) 'aside': aside,
          ...extra,
        });
        final res = await _send(
          client,
          _v2('/chat/stream'),
          headers,
          v2Body,
          firstByte,
          sse: true,
        );
        if (const {404, 405, 501, 503}.contains(res.statusCode)) {
          // Not deployed yet, or its database is not ready: use the older assistant for a while.
          _v2OffUntil = DateTime.now().add(const Duration(minutes: 30));
          await res.stream.drain<void>();
        } else if (res.statusCode == 429) {
          await res.stream.drain<void>(); // this traveller's v2 allowance; the older one may answer
        } else if (res.statusCode != 200) {
          await res.stream.drain<void>();
          throw http.ClientException('chat v2 ${res.statusCode}');
        } else {
          rich?.v2 = true;
          try {
            await for (final delta in _events(
              res,
              firstByte,
              onEvent: rich == null
                  ? null
                  : (e, d) {
                      if (e == 'where') {
                        missing = '${(d['where'] as Map?)?['how']}';
                      } else {
                        _onV2(rich, e, d);
                      }
                    },
            )) {
              if (delta.isEmpty) continue;
              wrote = true;
              yield delta;
            }
          } on ChatV2Failure catch (e) {
            // Busy models are busy for the older assistant too: let the phone answer instead.
            if (wrote || e.code == 'busy') rethrow;
            rich?.v2 = false;
          }
          if (wrote) return;
          if (canLocate && missing != null) {
            canLocate = false;
            if (await locate!() case final allowed?) {
              share = allowed;
              where = await _where(share, exact: missing == 'exact', asked: true);
            }
            useV2 = true;
            continue;
          }
          if (rich != null && rich.v2 && rich.cards.isNotEmpty) {
            yield 'Here is what I found.';
            return;
          }
        }
      }
      if (_onlyV2) throw const ChatV2Failure('unavailable', 'Only the newer assistant can do this.');
      if (!_streamUnsupported) {
        final res = await _send(
          client,
          _endpoint('/chat/stream'),
          headers,
          body,
          firstByte,
          sse: true,
        );
        if (res.statusCode == 404 ||
            res.statusCode == 405 ||
            res.statusCode == 501) {
          _streamUnsupported = true;
          await res.stream.drain<void>();
        } else if (res.statusCode != 200) {
          await res.stream.drain<void>();
          throw http.ClientException('chat stream ${res.statusCode}');
        } else if ((res.headers['content-type'] ?? '').contains(
          'application/json',
        )) {
          yield _messageOf(await res.stream.bytesToString());
          return;
        } else {
          await for (final delta in _events(res, firstByte)) {
            if (delta.isEmpty) continue;
            wrote = true;
            yield delta;
          }
          if (!wrote) throw const FormatException('empty answer');
          return;
        }
      }
      final res = await _send(
        client,
        _endpoint('/chat'),
        headers,
        body,
        firstByte,
      );
      final text = await res.stream.bytesToString();
      if (res.statusCode != 200)
        throw http.ClientException('chat ${res.statusCode}');
      yield _messageOf(text);
    } finally {
      client.close();
    }
  }

  Future<http.StreamedResponse> _send(
    http.Client client,
    Uri uri,
    Map<String, String> headers,
    String body,
    Duration firstByte, {
    bool sse = false,
  }) {
    final request = http.Request('POST', uri)
      ..headers.addAll(headers)
      ..body = body;
    if (sse) request.headers['Accept'] = 'text/event-stream';
    // Response headers (and so the first byte of a stream) must arrive within [firstByte].
    return client.send(request).timeout(firstByte);
  }

  static String _messageOf(String body) {
    final data = jsonDecode(body) as Map<String, Object?>;
    final message = (data['message'] ?? data['response']) as String? ?? '';
    if (message.trim().isEmpty) throw const FormatException('empty answer');
    return message;
  }

  /// A named chat v2 event: tool progress, a card, a button, suggestions.
  static void _onV2(RichTurn turn, String event, Map<Object?, Object?> data) {
    switch (event) {
      case 'tool':
        final t = (data['tool'] as Map?)?.cast<String, Object?>();
        final name = '${t?['name'] ?? ''}';
        if (t == null || chatToolHidden.contains(name)) return;
        if (t['state'] == 'started') {
          ToolActivity.instance.start('${t['label'] ?? 'Working'}');
          return;
        }
        final step = ToolActivity.instance.steps.value.reversed
            .where((s) => !s.done)
            .firstOrNull;
        if (step == null) return;
        step
          ..done = true
          ..failed = t['ok'] == false
          ..label = chatToolDone[name] ?? step.label;
        ToolActivity.instance.touch();
      case 'block':
        final b = (data['block'] as Map?)?.cast<String, Object?>();
        if (b == null) return;
        turn.addCard(b);
        if (b['type'] == 'did') unawaited(DidReminders.instance.carryOut(b));
      case 'action':
        final a = (data['action'] as Map?)?.cast<String, Object?>();
        if (a != null) turn.addAction(ChatAction.fromJson(a));
      case 'suggestions':
        final list = data['suggestions'];
        if (list is List) turn.setSuggestions([for (final x in list) '$x']);
      case 'done':
        final done = data['done'] as Map?;
        unawaited(MeStore.instance.refresh(now: true)); // they may have said where they are
        turn
          ..depth = done?['depth'] as String?
          ..flow = done?['flow_id'] as String?;
    }
  }

  /// Server-sent events as text deltas. Understands `data: {"delta": "..."}` (also `text`,
  /// `content`, `message`), `data: [DONE]`, and `event: error`; a `data:` line that is not JSON is
  /// taken as text. Other named events (chat v2's `tool`, `block`, `action`, `suggestions`) go to
  /// [onEvent].
  Stream<String> _events(
    http.StreamedResponse res,
    Duration firstByte, {
    void Function(String event, Map<Object?, Object?> data)? onEvent,
  }) async* {
    final lines = StreamIterator(
      res.stream.transform(utf8.decoder).transform(const LineSplitter()),
    );
    var event = '';
    final data = StringBuffer();
    var first = true;
    var finished = false;

    String? dispatch() {
      final d = data.toString().trim();
      final ev = event;
      data.clear();
      event = '';
      if (d.isEmpty) return null;
      if (d == '[DONE]') {
        finished = true;
        return null;
      }
      if (ev == 'error') {
        if (onEvent != null) {
          final j = (() {
            try {
              return jsonDecode(d);
            } on FormatException {
              return null;
            }
          })();
          if (j is Map)
            throw ChatV2Failure('${j['code'] ?? 'failed'}', '${j['error']}');
        }
        throw http.ClientException('stream error: $d');
      }
      try {
        final j = jsonDecode(d);
        if (j is Map) {
          if (ev == 'replace') return '$takeBack${j['replace'] ?? ''}';
          if (ev.isNotEmpty && ev != 'message') {
            if (ev == 'done') finished = true;
            onEvent?.call(ev, j);
            return null;
          }
          if (j['error'] != null)
            throw http.ClientException('stream error: ${j['error']}');
          final t = j['delta'] ?? j['text'] ?? j['content'] ?? j['message'];
          if (j['done'] == true && t == null) finished = true;
          return t is String ? t : null;
        }
        return j is String ? j : null;
      } on FormatException {
        return d;
      }
    }

    try {
      while (!finished &&
          await lines.moveNext().timeout(first ? firstByte : _streamIdle)) {
        first = false;
        final line = lines.current;
        if (line.isEmpty) {
          if (dispatch() case final out?) yield out;
        } else if (line.startsWith('data:')) {
          if (data.isNotEmpty) data.write('\n');
          data.write(line.substring(5).replaceFirst(RegExp(r'^ '), ''));
        } else if (line.startsWith('event:')) {
          event = line.substring(6).trim();
        }
      }
      if (!finished) {
        if (dispatch() case final out?) yield out;
      }
    } finally {
      await lines.cancel();
    }
  }

  /// Upcoming stops only (at most 5), with name, dates and city; no coordinates.
  static List<Map<String, Object?>> _itinerary(
    List<Map<String, dynamic>> rows,
  ) => [
    for (final d in upcomingStops(rows, DateTime.now()).take(5))
      {
        'date': '${d['date_range_start'] ?? ''}'.split('T').first,
        'location': d['name'] ?? d['city'] ?? '',
        'activities': const <String>[],
        if (d['city'] != null) 'notes': 'City: ${d['city']}',
      },
  ];

  static List<Map<String, Object?>> _health(List<Map<String, dynamic>> rows) =>
      [
        for (final c in rows)
          if ('${c['condition_name'] ?? ''}'.trim().isNotEmpty)
            {
              'condition': '${c['condition_name']}'.trim(),
              'severity': healthSeverity,
            },
      ];
}
