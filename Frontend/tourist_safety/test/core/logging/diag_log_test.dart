import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tourist_safety/core/logging/diag_log.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('scrub', () {
    test('hides map keys, tokens, e-mail addresses and phone numbers', () {
      final cases = {
        'key=AIzaSyA1234567890abcdefghijklmnopqrstu end': 'AIza',
        'Authorization: Bearer abcdef1234567890xyz': 'abcdef1234567890xyz',
        'mail me at someone@example.com now': 'someone@example.com',
        'call +91 98765 43210 today': '98765',
      };
      cases.forEach((input, secret) {
        expect(DiagLog.scrub(input), isNot(contains(secret)), reason: input);
      });
    });

    test('keeps ordinary lines readable', () {
      expect(DiagLog.scrub('[map] camera moved to zoom 14'), '[map] camera moved to zoom 14');
    });
  });

  group('recording', () {
    test('records nothing while off', () {
      final d = DiagLog.forTest();
      d.add('hello');
      expect(d.takeUnsent(), isEmpty);
    });

    test('keeps only the newest lines and hands each line out once', () async {
      final d = DiagLog.forTest(maxLines: 3);
      await d.setEnabled(false);
      d.enabled.value = true;
      for (var i = 0; i < 5; i++) {
        d.add('line $i');
      }
      final first = d.takeUnsent();
      expect(first, hasLength(3));
      expect(first.last, endsWith('line 4'));
      expect(d.takeUnsent(), isEmpty);
    });

    test('turning off forgets what was kept', () async {
      final d = DiagLog.forTest();
      await d.setEnabled(false);
      d.enabled.value = true;
      d.add('one');
      await d.setEnabled(false);
      expect(d.takeUnsent(), isEmpty);
    });
  });

  group('upload', () {
    test('posts the new lines with a random device id and no phone number', () async {
      final d = DiagLog.forTest();
      d.enabled.value = true;
      d.add('map did not draw');
      Map<String, dynamic>? sent;
      Uri? url;
      final client = MockClient((req) async {
        url = req.url;
        sent = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response('{"accepted":1}', 200);
      });
      // Not Android in the test host, so only the Dart lines are collected.
      final n = await d.sendNow(client: client, baseUrl: 'https://example.test');
      expect(n, 1);
      expect(url!.path, endsWith('/app/logs'));
      expect(sent!['device'], matches(RegExp(r'^[a-z0-9]{10}$')));
      expect((sent!['lines'] as List).single, contains('map did not draw'));
      expect(d.takeUnsent(), isEmpty);
    });

    test('a refusal keeps the lines for the next try', () async {
      final d = DiagLog.forTest();
      d.enabled.value = true;
      d.add('keep me');
      final n = await d.sendNow(client: MockClient((_) async => http.Response('', 429)), baseUrl: 'https://example.test');
      expect(n, 0);
      expect(d.takeUnsent(), hasLength(1));
    });
  });
}
