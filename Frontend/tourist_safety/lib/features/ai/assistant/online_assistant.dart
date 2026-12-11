import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:saarthi_core/saarthi_core.dart';

import '../../../services/api_service.dart';
import '../../../services/database_service.dart';
import 'assistant_language.dart';
import 'assistant_privacy.dart';
import 'assistant_router.dart';
import 'city_context.dart';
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
/// * Location: nothing, the city name, a position rounded to ~1 km, or to ~100 m ([share.location]).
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

/// The server assistant (Gemini with the backend's tools).
///
/// It asks `/api/chatbot/chat/stream` first (server-sent events, so words appear as they are
/// written) and falls back to `/api/chatbot/chat` (the whole answer at once) when the server has
/// no stream endpoint. A server that answers the stream URL with plain JSON is handled too.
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

  /// `<server>/api/chatbot<path>`, whether or not the configured base URL already ends in `/api`.
  Uri _endpoint(String path) {
    final base = _api.baseUrl
        .replaceFirst(RegExp(r'/api/?$'), '')
        .replaceFirst(RegExp(r'/$'), '');
    return Uri.parse('$base/api/chatbot$path');
  }

  @override
  Stream<String> ask(
    String question, {
    List<HistoryTurn> history = const [],
    ShareDecision share = ShareDecision.none,
    Duration firstByte = const Duration(seconds: 45),
    AssistantLanguage? replyLanguage,
  }) async* {
    final profile = await _db.getUserProfile();
    final userId = profile?.id;
    final where = share.location == LocationDetail.none
        ? (at: null, city: null, candidates: const <String>[])
        : await CityContext.instance.current();
    final body = jsonEncode(
      chatRequest(
        message: question,
        userId: userId ?? 'anonymous',
        share: share,
        at: where.at,
        city: where.city,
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

  /// Server-sent events as text deltas. Understands `data: {"delta": "..."}` (also `text`,
  /// `content`, `message`), `data: [DONE]`, and `event: error`; a `data:` line that is not JSON is
  /// taken as text.
  Stream<String> _events(http.StreamedResponse res, Duration firstByte) async* {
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
      if (ev == 'error') throw http.ClientException('stream error: $d');
      try {
        final j = jsonDecode(d);
        if (j is Map) {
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
