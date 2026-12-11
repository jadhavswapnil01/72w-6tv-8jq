import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tourist_safety/core/net/connectivity_service.dart';
import 'package:tourist_safety/core/net/saarthi_http_client.dart';

void main() {
  test('act offline refuses backend calls and lets other hosts through', () async {
    final net = ConnectivityService(changes: () => const Stream.empty(), check: () async => const []);
    addTearDown(net.stop);
    var calls = 0;
    final client = SaarthiHttpClient(
      net: net,
      backend: () => Uri.parse('https://api.saarthi.test/api'),
      inner: MockClient((_) async {
        calls++;
        return http.Response('ok', 200);
      }),
    );
    net.forcedOffline = true;
    await expectLater(client.get(Uri.parse('https://api.saarthi.test/api/chat')), throwsA(isA<SocketException>()));
    expect(calls, 0);
    final other = await client.get(Uri.parse('https://tiles.example.com/1/2/3.png'));
    expect(other.statusCode, 200);
    net.forcedOffline = false;
    expect((await client.get(Uri.parse('https://api.saarthi.test/api/chat'))).statusCode, 200);
  });
}
