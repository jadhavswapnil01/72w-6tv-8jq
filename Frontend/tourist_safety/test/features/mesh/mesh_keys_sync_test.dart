import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:tourist_safety/features/mesh/mesh_keys_sync.dart';

final _key16 = base64.encode(List.filled(16, 7));
final _key32 = base64.encode(List.filled(32, 9));

Map<String, Object?> _identity() => {'mesh_id': 4097, 'mesh_key': _key16, 'release_key': _key32, 'x25519_pub': 'AAAA'};

Map<String, Object?> _peers() => {
      'groups': [
        {
          'group_id': 'g1',
          'name': 'Trek',
          'group_key': _key32,
          'key_version': 1,
          'members': [
            {'tourist_id': 11, 'name': 'Asha', 'mesh_id': 12, 'mesh_key': _key16, 'x25519_pub': 'AAAA'},
            {'tourist_id': 13, 'name': 'Ravi', 'mesh_id': 14, 'mesh_key': 'not base64!', 'x25519_pub': 'AAAA'},
          ],
        },
        {
          'group_id': 'g2',
          'name': 'Family',
          'group_key': _key32,
          'key_version': 2,
          'members': [
            {'tourist_id': 11, 'name': 'Asha', 'mesh_id': 12, 'mesh_key': _key16, 'x25519_pub': 'AAAA'},
            {'tourist_id': 15, 'name': 'Meera', 'mesh_id': 16, 'mesh_key': _key16},
          ],
        },
      ],
    };

void main() {
  test('keys from the server: own identity, and each readable member once', () {
    final keys = meshKeysFrom(_identity(), _peers());
    expect(keys.identity.meshId, 4097);
    expect(keys.identity.meshKey, Uint8List.fromList(List.filled(16, 7)));
    expect(keys.identity.releaseKey.length, 32);
    expect(keys.peers.map((p) => (p.meshId, p.touristId, p.name)), [(12, '11', 'Asha'), (16, '15', 'Meera')]);
  });

  group('sync', () {
    late List<(MeshIdentityKeys?, List<MeshPeerKeys>)> applied;
    late List<http.BaseRequest> requests;

    MeshKeysSync sync(http.Response Function(http.Request) respond) => MeshKeysSync(
          client: MockClient((req) async {
            requests.add(req);
            return respond(req);
          }),
          baseUrl: () => 'https://h/api',
          headers: () async => {'Authorization': 'Bearer tok'},
          apply: (identity, peers) async => applied.add((identity, peers)),
        );

    setUp(() {
      applied = [];
      requests = [];
    });

    test('fetches identity and peers with the session token and hands them to the core', () async {
      final ok = await sync((req) => http.Response(
            jsonEncode(req.url.path.endsWith('/mesh/identity') ? _identity() : _peers()),
            200,
          )).sync();
      expect(ok, isTrue);
      expect(requests.map((r) => r.url.toString()).toSet(), {'https://h/api/mesh/identity', 'https://h/api/mesh/peers'});
      expect(requests.every((r) => r.headers['Authorization'] == 'Bearer tok'), isTrue);
      expect(applied.single.$1!.meshId, 4097);
      expect(applied.single.$2.length, 2);
    });

    test('a failed or refused fetch keeps the keys the phone already has', () async {
      expect(await sync((_) => http.Response('down', 502)).sync(), isFalse);
      expect(await sync((_) => http.Response('{"detail":"expired"}', 401)).sync(), isFalse);
      expect(await sync((_) => http.Response('<html>', 200)).sync(), isFalse);
      expect(
        await MeshKeysSync(
          client: MockClient((_) async => throw http.ClientException('offline')),
          baseUrl: () => 'https://h/api',
          headers: () async => const {},
          apply: (i, p) async => applied.add((i, p)),
        ).sync(),
        isFalse,
      );
      expect(applied, isEmpty, reason: 'nothing was replaced');
    });

    test('signing out clears the keys', () async {
      await sync((_) => http.Response('', 500)).clear();
      expect(applied.single.$1, isNull);
      expect(applied.single.$2, isEmpty);
    });
  });
}
