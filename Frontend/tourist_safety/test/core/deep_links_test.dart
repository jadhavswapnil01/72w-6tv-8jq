import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/core/deeplinks/deep_link_service.dart';

void main() {
  group('DeepLinks.routeFor', () {
    String? r(String s) => DeepLinks.routeFor(Uri.parse(s));

    test('host-style saarthi links become app routes', () {
      expect(r('saarthi://home'), '/home');
      expect(r('saarthi://groups/g1'), '/groups/g1');
      expect(r('saarthi://groups/g1/live/s9'), '/groups/g1/live/s9');
      expect(r('saarthi://chat/dm-abc'), '/chat/dm-abc');
      expect(r('saarthi://sos/mesh/0a0b0c0d'), '/sos/mesh/0a0b0c0d');
    });

    test('path-style saarthi links work too', () {
      expect(r('saarthi:///alerts/12'), '/alerts/12');
      expect(r('saarthi:/settings/storage'), '/settings/storage');
    });

    test('query is stripped from external saarthi links', () => expect(r('saarthi://alerts/5?src=push'), '/alerts/5'));

    test('unknown saarthi paths fall back to home', () {
      expect(r('saarthi://nope'), '/home');
      expect(r('saarthi://'), '/home');
      expect(r('saarthi://splash'), '/home');
    });

    test('other schemes are ignored', () {
      expect(r('https://example.com/home'), isNull);
      expect(r('intent://groups/g1'), isNull);
    });
  });

  group('DeepLinks.routeForPayload (FCM / notification route strings)', () {
    test('accepts known routes', () {
      expect(DeepLinks.routeForPayload('/groups/g1/live/s1'), '/groups/g1/live/s1');
      expect(DeepLinks.routeForPayload('/chat/c1'), '/chat/c1');
    });
    test('rejects junk and empties', () {
      expect(DeepLinks.routeForPayload(null), isNull);
      expect(DeepLinks.routeForPayload(''), isNull);
      expect(DeepLinks.routeForPayload('https://x.y/home'), isNull);
      expect(DeepLinks.routeForPayload('/nope'), '/home');
    });
  });

  test('handle() navigates once per link even when the initial link is also streamed', () {
    final went = <String>[];
    var now = DateTime(2026, 12, 3, 10);
    final links = DeepLinks(go: went.add, clock: () => now);
    links.handle(Uri.parse('saarthi://groups/g1'));
    links.handle(Uri.parse('saarthi://groups/g1'));
    expect(went, ['/groups/g1']);
    now = now.add(const Duration(seconds: 5));
    links.handle(Uri.parse('saarthi://groups/g1'));
    links.handle(Uri.parse('https://example.com'));
    expect(went, ['/groups/g1', '/groups/g1']);
  });
}
