import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tourist_safety/core/storage/secure_token_store.dart';
import 'package:tourist_safety/features/ai/rag/city_guides_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the app asks for guides as the signed-in traveller, not as a stranger', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final now = DateTime.now();
    await SecureTokenStore.instance.write(AuthTokenRecord(
      tokenId: 'me',
      accessToken: 'my-key',
      tokenType: 'bearer',
      createdAt: now,
      expiresAt: now.add(const Duration(days: 100)),
    ));
    final asked = <String, String?>{};
    final server = MockClient((r) async {
      asked[r.url.path] = r.headers['Authorization'];
      // What the real server does with a stranger.
      if (r.headers['Authorization'] == null) return http.Response('{"detail":"Not authenticated"}', 401);
      return r.url.path.endsWith('/pack') ? http.Response('', 404) : http.Response(jsonEncode({'cities': const []}), 200);
    });

    final guides = CityGuidesService.create(client: server, baseUrl: () => 'https://saarthi.test');
    final plan = await guides.prefetchPlan(trip: const [], have: const {});
    await guides.downloadPack(5).catchError((Object _) => null);

    expect(asked, {'/v2/kb/prefetch': 'Bearer my-key', '/v2/cities/5/kb/pack': 'Bearer my-key'});
    expect(plan, isNotNull);
  });
}
