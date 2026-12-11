import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/core/net/connectivity_service.dart';
import 'package:tourist_safety/core/net/outbox_net_guard.dart';
import 'package:tourist_safety/features/chat/data/chat_models.dart';
import 'package:tourist_safety/features/chat/transport/chat_transport_selector.dart';
import 'package:tourist_safety/features/chat/transport/routing_sender.dart';

NetState net({bool online = true, bool validated = true, Transport t = Transport.cellular, int? level, int? rtt}) =>
    NetState(
      online: online,
      internet: online ? Reach.yes : Reach.no,
      backend: validated ? Reach.yes : Reach.no,
      transport: t,
      cellularLevel: level,
      backendRttMs: rtt,
      backendRttAt: rtt == null ? null : DateTime.now(),
    );

void main() {
  const select = ChatTransportSelector.select;

  test('Wi-Fi with the server reachable goes over the internet', () {
    expect(select(net(t: Transport.wifi, rtt: 3000)), ChatRoute.internet);
  });

  test('mobile data goes over the internet with a usable signal or a quick server', () {
    expect(select(net(level: 3, rtt: 2500)), ChatRoute.internet);
    expect(select(net(level: 1, rtt: 800)), ChatRoute.internet);
    expect(select(net()), ChatRoute.internet, reason: 'nothing known against it, and the server answered');
  });

  test('weak cellular but server usable goes over the internet', () {
    expect(select(net(level: 0, rtt: 4000)), ChatRoute.internet);
    expect(select(net(level: 1, rtt: 3500)), ChatRoute.internet);
  });

  test('guard blocked goes nearby', () {
    expect(select(net(t: Transport.wifi), guardBlocked: true), ChatRoute.mesh);
  });

  test('no server (offline, or a link without internet) means phones nearby', () {
    expect(select(net(online: false, validated: false, t: Transport.none)), ChatRoute.mesh);
    expect(select(net(t: Transport.wifi, validated: false)), ChatRoute.mesh);
  });

  group('RoutingSender', () {
    ChatMessage msg() => ChatMessage(
          id: 'm1', conversationId: 'g-1', senderId: 'u1', kind: ChatKind.text, body: 'hi',
          origin: ChatOrigin.online, createdAt: DateTime(2026, 12, 9).millisecondsSinceEpoch, state: DeliveryState.sending,
        );

    test('two network failures within 20 s send the next message nearby without trying the server', () async {
      var t = DateTime(2026, 12, 9, 12);
      final guard = OutboxNetGuard(now: () => t);
      final calls = <String>[];
      final sender = RoutingSender(
        net: () => net(t: Transport.wifi),
        online: (_) async { calls.add('online'); return SendOutcome.offline; },
        nearby: (_) async { calls.add('nearby'); return SendOutcome.queuedNearby; },
        guard: guard,
      );
      await sender.send(msg());
      t = t.add(const Duration(seconds: 5));
      await sender.send(msg());
      expect(guard.blocked, isTrue);
      calls.clear();
      await sender.send(msg());
      expect(calls, ['nearby']);
    });

    test('a sent message clears the guard', () async {
      final guard = OutboxNetGuard();
      final sender = RoutingSender(
        net: () => net(t: Transport.wifi),
        online: (_) async => SendOutcome.sent,
        nearby: (_) async => SendOutcome.queuedNearby,
        guard: guard,
      );
      guard.failed();
      await sender.send(msg());
      guard.failed();
      expect(guard.blocked, isFalse);
    });
  });
}
