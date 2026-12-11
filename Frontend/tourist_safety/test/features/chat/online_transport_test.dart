import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tourist_safety/features/chat/data/chat_models.dart';
import 'package:tourist_safety/features/chat/transport/online_transport.dart';

ChatMessage msg({ChatKind kind = ChatKind.text, String? path}) => ChatMessage(
  id: 'm-1',
  conversationId: 'g-1',
  senderId: 'me',
  kind: kind,
  body: kind == ChatKind.text ? 'hi' : null,
  mediaPath: path,
  durationMs: path == null ? null : 3000,
  origin: ChatOrigin.online,
  createdAt: 1000,
  state: DeliveryState.sending,
);

void main() {
  late List<http.BaseRequest> requests;

  OnlineChatApi api(
    Future<http.Response> Function(http.Request) handler, {
    void Function(String groupId, int? version)? photoSeen,
  }) => OnlineChatApi(
    client: MockClient((r) {
      requests.add(r);
      return handler(r);
    }),
    baseUrl: () => 'https://api.test',
    headers: () async => {'Authorization': 'Bearer t'},
    meId: 'me',
    photoSeen: photoSeen,
  );

  setUp(() => requests = []);

  test("the conversation list says which photo each group has now", () async {
    final seen = <(String, int?)>[];
    final a = api(
      (r) async => http.Response(
        jsonEncode({
          'conversations': [
            {
              'id': 'c-1',
              'kind': 'group',
              'title': 'Goa',
              'group_id': 'grp-1',
              'photo_version': 77,
              'updated_at': 1,
            },
            {
              'id': 'c-2',
              'kind': 'group',
              'title': 'Pune',
              'group_id': 'grp-2',
              'photo_version': null,
              'updated_at': 1,
            },
            {
              'id': 'c-3',
              'kind': 'group',
              'title': 'Old server',
              'group_id': 'grp-3',
              'updated_at': 1,
            },
            {
              'id': 'dm-1',
              'kind': 'direct',
              'title': 'Asha',
              'peer_id': 'a',
              'updated_at': 1,
            },
          ],
        }),
        200,
      ),
      photoSeen: (id, v) => seen.add((id, v)),
    );
    expect((await a.conversations()).length, 4);
    expect(seen, [
      ('grp-1', 77),
      ('grp-2', null),
    ], reason: 'a server that does not say is not "no photo"');
  });

  test('a text message is posted once with its id, kind and time', () async {
    final a = api((r) async => http.Response('{}', 200));
    expect(await a.send(msg()), SendOutcome.sent);
    final r = requests.single as http.Request;
    expect(
      r.url.toString(),
      'https://api.test/chat/conversations/g-1/messages',
    );
    expect(jsonDecode(r.body), {
      'id': 'm-1',
      'kind': 'text',
      'body': 'hi',
      'created_at': 1000,
      'origin': 'online',
    });
  });

  test(
    'the backend refusing stops the retries; anything else retries later',
    () async {
      expect(
        await api((r) async => http.Response('no', 403)).send(msg()),
        SendOutcome.refused,
      );
      expect(
        await api((r) async => http.Response('bad', 422)).send(msg()),
        SendOutcome.refused,
      );
      expect(
        await api((r) async => http.Response('oops', 502)).send(msg()),
        SendOutcome.retryLater,
      );
      expect(
        await api(
          (r) async => throw const SocketException('no route'),
        ).send(msg()),
        SendOutcome.retryLater,
      );
    },
  );

  test(
    'a direct conversation the server does not know yet waits instead of failing',
    () async {
      final dm = msg().copyWith();
      final direct = ChatMessage(
        id: 'm-9',
        conversationId: 'dm-abc',
        senderId: 'me',
        kind: ChatKind.text,
        body: 'hi',
        origin: ChatOrigin.mesh,
        createdAt: 1,
        state: DeliveryState.nearby,
      );
      expect(
        await api((r) async => http.Response('no', 404)).send(direct),
        SendOutcome.retryLater,
      );
      expect(
        await api((r) async => http.Response('no', 403)).send(direct),
        SendOutcome.retryLater,
      );
      expect(
        await api((r) async => http.Response('no', 403)).send(dm),
        SendOutcome.refused,
        reason: 'a group still refuses',
      );
    },
  );

  test('a voice note is uploaded first and the message points at it', () async {
    final file = File('${Directory.systemTemp.path}/saarthi_voice_test.m4a')
      ..writeAsBytesSync(List.filled(300, 7));
    addTearDown(file.deleteSync);
    final a = api(
      (r) async => r.url.path.endsWith('/chat/media')
          ? http.Response('{"media_id":"media-1"}', 200)
          : http.Response('{}', 200),
    );
    expect(
      await a.send(msg(kind: ChatKind.voice, path: file.path)),
      SendOutcome.sent,
    );
    expect(requests.map((r) => r.url.path), [
      '/chat/media',
      '/chat/conversations/g-1/messages',
    ]);
    expect(
      jsonDecode((requests.last as http.Request).body)['media_id'],
      'media-1',
    );
  });

  test('conversations and pages are read from the backend', () async {
    final a = api(
      (r) async => r.url.path.endsWith('/conversations')
          ? http.Response(
              jsonEncode({
                'conversations': [
                  {
                    'id': 'g-1',
                    'kind': 'group',
                    'title': 'Goa',
                    'unread': 2,
                    'updated_at': 5,
                  },
                ],
              }),
              200,
            )
          : http.Response(
              jsonEncode({
                'messages': [
                  {
                    'id': 'x',
                    'conversation_id': 'g-1',
                    'sender_id': 'me',
                    'kind': 'text',
                    'body': 'yo',
                    'origin': 'online',
                    'created_at': 4,
                  },
                ],
              }),
              200,
            ),
    );
    final list = await a.conversations();
    expect(list.single.title, 'Goa');
    expect(list.single.unread, 2);
    final page = await a.messages('g-1', before: 10);
    expect(requests.last.url.queryParameters, {'before': '10', 'limit': '50'});
    expect(
      page.single.state,
      DeliveryState.sent,
      reason: 'my own message, from the backend',
    );
  });
}
