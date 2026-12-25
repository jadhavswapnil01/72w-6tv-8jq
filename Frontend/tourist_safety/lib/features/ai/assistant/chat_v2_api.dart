import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../../services/api_service.dart';
import '../../../services/database_service.dart';

/// One thing Saarthi remembers about the traveller ("Food: vegetarian").
@immutable
class MemoryItem {
  const MemoryItem({
    required this.key,
    required this.label,
    required this.value,
    this.source,
  });

  factory MemoryItem.fromJson(Map<String, Object?> j) => MemoryItem(
    key: '${j['key'] ?? 'other'}',
    label: '${j['label'] ?? j['key'] ?? ''}',
    value: '${j['value'] ?? ''}',
    source: j['source'] as String?,
  );

  final String key;
  final String label;
  final String value;

  /// "chat" (Saarthi noted it from a message) or "user" (added on the memory screen).
  final String? source;
}

class ChatV2Exception implements Exception {
  const ChatV2Exception(this.message, {this.status});

  final String message;

  /// What the server answered with, when it answered at all.
  final int? status;

  @override
  String toString() => message;
}

/// The small calls around Saarthi chat v2: memory, card edits, and adding a stop to the trip.
class ChatV2Api {
  ChatV2Api({ApiService? api, http.Client? client})
    : _api = api ?? ApiService(),
      _client = client ?? http.Client();

  static final instance = ChatV2Api();

  final ApiService _api;
  final http.Client _client;

  String get _base => _api.baseUrl
      .replaceFirst(RegExp(r'/api/?$'), '')
      .replaceFirst(RegExp(r'/$'), '');

  Future<Map<String, String>> _headers() async => {
    ...await _api.getHeaders(includeAuth: true),
    'Content-Type': 'application/json',
  };

  Future<Object?> _call(
    String method,
    String path, {
    Object? body,
    Map<String, String>? query,
    Duration patience = const Duration(seconds: 20),
  }) async {
    final uri = Uri.parse('$_base$path').replace(queryParameters: query);
    final req = http.Request(method, uri)..headers.addAll(await _headers());
    if (body != null) req.body = jsonEncode(body);
    final res = await http.Response.fromStream(
      await _client.send(req).timeout(patience),
    );
    if (res.statusCode == 503)
      throw const ChatV2Exception(
        'This needs the new Saarthi server, which is not running yet.',
        status: 503,
      );
    if (res.statusCode >= 400) {
      var detail = 'Saarthi could not do that (${res.statusCode}).';
      try {
        final j = jsonDecode(res.body);
        if (j is Map && j['detail'] is String) detail = j['detail'] as String;
      } on FormatException {
        // keep the generic text
      }
      throw ChatV2Exception(detail, status: res.statusCode);
    }
    return res.body.isEmpty ? null : jsonDecode(res.body);
  }

  /// A call to another `/v2` endpoint (alerts, zones), with the same errors as the rest.
  Future<Object?> send(
    String method,
    String path, {
    Object? body,
    Map<String, String>? query,
    Duration patience = const Duration(seconds: 20),
  }) => _call(method, path, body: body, query: query, patience: patience);

  /// What Saarthi remembers, and the labels of the kinds it can remember.
  Future<(List<MemoryItem>, Map<String, String>)> memory() async {
    final j = await _call('GET', '/v2/me/memory') as Map;
    return (
      [
        for (final m in (j['items'] as List? ?? const []).whereType<Map>())
          MemoryItem.fromJson(m.cast<String, Object?>()),
      ],
      (j['keys'] as Map? ?? const {}).map((k, v) => MapEntry('$k', '$v')),
    );
  }

  Future<void> remember(String key, String value) =>
      _call('PUT', '/v2/me/memory', body: {'key': key, 'value': value});

  /// Deletes one item, or everything when [key] is null.
  Future<void> forget([String? key]) => _call(
    'DELETE',
    '/v2/me/memory',
    query: key == null ? null : {'key': key},
  );

  /// Tells the server the traveller changed a card, so the next answer knows ("moved X to 5 pm"); a day plan goes with it
  /// whole ([card]). Best effort: the change is already kept on the phone.
  Future<void> cardChanged(
    String conversationId,
    String cardId,
    String summary, {
    Map<String, Object?>? card,
  }) async {
    try {
      await _call(
        'POST',
        '/v2/chat/block-event',
        body: {
          'conversation_id': conversationId,
          'block_id': cardId.length > 80 ? cardId.substring(0, 80) : cardId,
          'summary': summary.length > 500 ? summary.substring(0, 500) : summary,
          'card': ?card,
        },
      );
    } catch (e) {
      debugPrint('[assistant] card change not sent: $e');
    }
  }

  /// Adds a stop to the traveller's trip on the server and on the phone. False when it was
  /// already there.
  Future<bool> addTripStop({
    required String name,
    required double lat,
    required double lng,
    String? city,
    String? date,
  }) async {
    final j =
        await _call(
              'POST',
              '/issuance/my-itinerary/destinations',
              body: {
                'name': name,
                'latitude': lat,
                'longitude': lng,
                'city': ?city,
                'date_range_start': ?date,
                'date_range_end': ?date,
                'is_ai_suggestion': true,
              },
            )
            as Map;
    final d = (j['destination'] as Map?)?.cast<String, Object?>();
    final db = DatabaseService();
    final userId = (await db.getUserProfile())?.id;
    if (d != null && userId != null) {
      final count = (await db.getDestinations(userId)).length;
      await db.saveDestination(
        id: '${d['id']}',
        userId: userId,
        name: '${d['name']}',
        latitude: (d['latitude'] as num?)?.toDouble() ?? lat,
        longitude: (d['longitude'] as num?)?.toDouble() ?? lng,
        dateRangeStart: d['date_range_start'] as String?,
        dateRangeEnd: d['date_range_end'] as String?,
        city: d['city'] as String?,
        placeId: d['place_id'] as String?,
        isAiSuggestion: true,
        orderIndex: count,
      );
    }
    return j['added'] == true;
  }
}
