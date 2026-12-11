import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/core/net/connectivity_service.dart';

void main() {
  group('transportOf', () {
    test('no results or only none means offline', () {
      expect(ConnectivityService.transportOf(const []), Transport.none);
      expect(ConnectivityService.transportOf(const [ConnectivityResult.none]), Transport.none);
    });

    test('prefers ethernet, then wifi, then cellular', () {
      expect(
        ConnectivityService.transportOf(const [ConnectivityResult.mobile, ConnectivityResult.wifi]),
        Transport.wifi,
      );
      expect(ConnectivityService.transportOf(const [ConnectivityResult.mobile]), Transport.cellular);
      expect(
        ConnectivityService.transportOf(const [ConnectivityResult.wifi, ConnectivityResult.ethernet]),
        Transport.ethernet,
      );
      expect(ConnectivityService.transportOf(const [ConnectivityResult.vpn]), Transport.vpn);
      expect(ConnectivityService.transportOf(const [ConnectivityResult.bluetooth]), Transport.other);
    });
  });

  group('ConnectivityService', () {
    late StreamController<List<ConnectivityResult>> changes;
    late List<ConnectivityResult> initial;
    late int probes;
    late int? probeResult;
    late ConnectivityService service;

    setUp(() {
      changes = StreamController<List<ConnectivityResult>>.broadcast();
      initial = const [ConnectivityResult.wifi];
      probes = 0;
      probeResult = 120;
      service = ConnectivityService(
        changes: () => changes.stream,
        check: () async => initial,
        probe: () async {
          probes++;
          return probeResult;
        },
        retryDelay: (_) => const Duration(hours: 1), // retries are tested via probeNow
      );
    });

    tearDown(() async {
      service.stop();
      await changes.close();
    });

    test('start reads the link, then probes the backend', () async {
      await service.start();
      expect(service.current.online, isTrue);
      expect(service.current.transport, Transport.wifi);
      expect(service.current.validated, isTrue);
      expect(service.current.backendRttMs, 120);
      expect(probes, 1);
    });

    test('losing the link is offline at once and does not probe', () async {
      await service.start();
      final next = service.states.first;
      changes.add(const [ConnectivityResult.none]);
      final s = await next;
      expect(s.online, isFalse);
      expect(s.validated, isFalse);
      expect(s.transport, Transport.none);
      expect(probes, 1);
    });

    test('a failed probe leaves the link online but not validated', () async {
      probeResult = null;
      await service.start();
      expect(service.current.online, isTrue);
      expect(service.current.validated, isFalse);
    });

    test('reportUnreachable invalidates and re-probes; reportReachable validates without probing', () async {
      await service.start();
      probeResult = null;
      await service.reportUnreachable();
      expect(service.current.validated, isFalse);
      expect(probes, 2);
      service.reportReachable(rttMs: 80);
      expect(service.current.validated, isTrue);
      expect(service.current.backendRttMs, 80);
      expect(probes, 2);
    });

    test('states emits only on change', () async {
      await service.start();
      final seen = <NetState>[];
      final sub = service.states.listen(seen.add);
      service.reportReachable(rttMs: 120);
      changes.add(const [ConnectivityResult.wifi]);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      expect(seen, isEmpty);
    });
  });
}
