import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../../core/net/connectivity_service.dart';
import '../../../core/net/missing_endpoint.dart';

import 'package:flutter/foundation.dart';
import 'package:crypto/crypto.dart' show sha256;
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import '../data/chat_models.dart';

/// The backend's `/chat` endpoints (design D8). Live messages arrive on the tourist SSE stream.
class OnlineChatApi implements ChatBackend {
  OnlineChatApi({
    required this.client,
    required this.baseUrl,
    required this.headers,
    required this.meId,
    this.photoSeen,
  });

  /// Told each group's current photo version as the conversation list arrives.
  final void Function(String groupId, int? version)? photoSeen;

  final http.Client client;
  final String Function() baseUrl;
  final Future<Map<String, String>> Function() headers;
  final String meId;

  static const _timeout = Duration(seconds: 20);

  Uri _u(String path, [Map<String, String>? query]) =>
      Uri.parse('${baseUrl()}$path').replace(queryParameters: query);

  Future<Map<String, Object?>> _get(
    String path, [
    Map<String, String>? query,
  ]) async {
    final r = await client
        .get(_u(path, query), headers: await headers())
        .timeout(_timeout);
    if (r.statusCode != 200) throw HttpException('GET $path: ${r.statusCode}');
    return (jsonDecode(r.body) as Map).cast<String, Object?>();
  }

  Future<http.Response> _post(String path, Object body) async => client
      .post(
        _u(path),
        headers: {...await headers(), 'Content-Type': 'application/json'},
        body: jsonEncode(body),
      )
      .timeout(_timeout);

  /// Posts a message this phone received over Bluetooth, signed by its sender, so the server stores it as theirs.
  /// Returns who is known to have it. Throws [RelayRefused] when the server will not take it.
  Future<Set<String>> relay(ChatMessage m, String signatureB64) async {
    final res = await _post('/chat/relay', {
      'conversation_id': m.conversationId,
      'id': m.id,
      'sender_id': m.senderId,
      'kind': m.kind.name,
      'body': m.body ?? '',
      'reply_to': ?m.replyTo,
      'created_at': m.createdAt,
      'content_sha256': sha256.convert(utf8.encode(m.body ?? '')).toString(),
      'signature': signatureB64,
    });
    if (res.statusCode == 403 || res.statusCode == 409 || res.statusCode == 422) throw RelayRefused(res.statusCode);
    if (res.statusCode != 200) throw http.ClientException('relay failed: ${res.statusCode}');
    return ((jsonDecode(res.body) as Map)['have'] as List).cast<String>().toSet();
  }

  @override
  Future<List<ChatConversation>> conversations() async {
    final list = ((await _get('/chat/conversations'))['conversations'] as List)
        .cast<Map<String, dynamic>>();
    for (final c in list) {
      // Only when the server says: an older one that leaves it out has not said "no photo".
      if (c['group_id'] case final String group
          when c.containsKey('photo_version')) {
        photoSeen?.call(group, (c['photo_version'] as num?)?.toInt());
      }
    }
    return [for (final c in list) ChatConversation.fromServer(c, meId: meId)];
  }

  @override
  Future<List<ChatMessage>> messages(
    String conversationId, {
    int? before,
    int limit = 50,
  }) async {
    final page = await _get('/chat/conversations/$conversationId/messages', {
      'before': ?before?.toString(),
      'limit': '$limit',
    });
    return [
      for (final m in (page['messages'] as List).cast<Map<String, dynamic>>())
        ChatMessage.fromServer(m, meId: meId),
    ];
  }

  @override
  Future<void> markRead(String conversationId, int upTo) async {
    final r = await _post('/chat/conversations/$conversationId/read', {
      'up_to': upTo,
    });
    if (r.statusCode != 200) throw HttpException('read: ${r.statusCode}');
  }

  @override
  Future<ChatConversation> openDirect(String peerId) async {
    final r = await _post('/chat/conversations/direct', {'peer_id': peerId});
    if (r.statusCode != 200) throw HttpException('direct: ${r.statusCode}');
    return ChatConversation.fromServer(
      (jsonDecode(r.body) as Map).cast<String, dynamic>(),
      meId: meId,
    );
  }

  /// One message to the backend (a voice note's audio goes up first).
  Future<SendOutcome> send(ChatMessage m) async {
    try {
      var mediaId = m.mediaId;
      if (m.kind == ChatKind.voice && mediaId == null) {
        final path = m.mediaPath;
        if (path == null || !File(path).existsSync())
          return SendOutcome.refused;
        final up = http.MultipartRequest('POST', _u('/chat/media'))
          ..headers.addAll(await headers())
          ..fields['conversation_id'] = m.conversationId
          ..files.add(
            await http.MultipartFile.fromPath(
              'file',
              path,
              contentType: _audioType(path),
            ),
          );
        final res = await http.Response.fromStream(
          await client.send(up).timeout(_timeout),
        );
        if (res.statusCode != 200) return _outcome(res.statusCode);
        mediaId = (jsonDecode(res.body) as Map)['media_id'] as String;
      }
      final body = m.toServer();
      if (mediaId != null) body['media_id'] = mediaId;
      final status = (await _post(
        '/chat/conversations/${m.conversationId}/messages',
        body,
      )).statusCode;
      // A direct conversation started offline is unknown to the server until the next sync makes it.
      if ((status == 403 || status == 404) &&
          m.conversationId.startsWith('dm-'))
        return SendOutcome.retryLater;
      return _outcome(status);
    } on SocketException catch (e) {
      return _unreachable(m, e);
    } on TimeoutException catch (e) {
      return _unreachable(m, e);
    } on http.ClientException catch (e) {
      return _unreachable(m, e);
    } catch (e) {
      debugPrint('[chat] ${m.id} not sent: $e');
      return SendOutcome.retryLater;
    }
  }

  /// The attempt itself proved the network path is down: say so (the app-wide state re-checks) and let
  /// RoutingSender fall back to Bluetooth immediately.
  SendOutcome _unreachable(ChatMessage m, Object e) {
    debugPrint('[chat] ${m.id} not sent, network: $e');
    unawaited(ConnectivityService.instance.reportUnreachable());
    return SendOutcome.offline;
  }

  final _receiptsEndpoint = MissingEndpoint();

  /// "Typing" or "stopped" for the other members' live streams (spec §5.21); nothing is stored.
  Future<void> typing(String conversationId, bool on) async {
    final r = await _post('/chat/conversations/$conversationId/typing', {
      'state': on ? 'typing' : 'stopped',
    });
    if (r.statusCode < 200 || r.statusCode >= 300)
      throw HttpException('typing: ${r.statusCode}');
  }

  /// My "delivered"/"read" receipts for messages I received.
  Future<void> sendReceipts(
    String conversationId,
    List<String> messageIds,
    ReceiptState state,
  ) async {
    if (!_receiptsEndpoint.worthAsking) return;
    final r = await _post('/chat/receipts', {
      'conversation_id': conversationId,
      'message_ids': messageIds,
      'state': state.name,
    });
    if (_receiptsEndpoint.missingIn(r)) return;
    if (r.statusCode < 200 || r.statusCode >= 300)
      throw HttpException('receipts: ${r.statusCode}'); // kept and sent again later
  }

  /// The server's receipts for my messages (who got which).
  Future<List<({String messageId, String memberId, ReceiptState state})>>
  receipts(List<String> messageIds) async {
    if (!_receiptsEndpoint.worthAsking) return const [];
    final r = await _post('/chat/receipts/query', {'message_ids': messageIds});
    if (_receiptsEndpoint.missingIn(r)) return const [];
    if (r.statusCode != 200)
      throw HttpException('receipts query: ${r.statusCode}');
    final list = ((jsonDecode(r.body) as Map)['receipts'] as List)
        .cast<Map<String, dynamic>>();
    return [
      for (final j in list)
        (
          messageId: j['message_id'] as String,
          memberId: '${j['member_id']}',
          state: j['state'] == 'read'
              ? ReceiptState.read
              : ReceiptState.delivered,
        ),
    ];
  }

  Future<Uint8List?> media(String mediaId) async {
    final r = await client
        .get(_u('/chat/media/$mediaId'), headers: await headers())
        .timeout(_timeout);
    return r.statusCode == 200 ? r.bodyBytes : null;
  }

  static SendOutcome _outcome(int status) => switch (status) {
    >= 200 && < 300 => SendOutcome.sent,
    400 || 403 || 404 || 409 || 413 || 415 || 422 => SendOutcome.refused,
    _ => SendOutcome.retryLater,
  };

  static MediaType _audioType(String path) =>
      path.endsWith('.ogg') || path.endsWith('.opus')
      ? MediaType('audio', 'ogg')
      : MediaType('audio', 'mp4');
}
