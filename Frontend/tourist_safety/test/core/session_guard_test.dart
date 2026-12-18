import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/core/session/session_guard.dart';

void main() {
  group('verdictFor: only the server saying no signs out', () {
    test('200 keeps the session', () => expect(verdictFor(200), SessionVerdict.valid));
    test('401 rejects it', () => expect(verdictFor(401), SessionVerdict.rejected));
    test(
      'old server: 404 User not found rejects it',
      () => expect(verdictFor(404, body: '{"detail":"User not found"}'), SessionVerdict.rejected),
    );
    test('other 404 proves nothing', () => expect(verdictFor(404, body: '<html>'), SessionVerdict.unknown));
    test('server down or restarting proves nothing', () {
      for (final s in [500, 502, 503, 504, 429, 408]) {
        expect(verdictFor(s), SessionVerdict.unknown, reason: '$s');
      }
    });
    test(
      'a tunnel error page proves nothing',
      () => expect(verdictFor(401, headers: {'ngrok-error-code': 'ERR_NGROK_3200'}), SessionVerdict.unknown),
    );
  });
}
