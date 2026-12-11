// test/core/net/connectivity_service_test.dart  -- NEW FILE
import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/core/net/connectivity_service.dart';

void main() {
  late StreamController<List<ConnectivityResult>> link;
  late List<ConnectivityResult> now;
  var internet = InternetCheck.yes;
  int? backend = 40;

  ConnectivityService make() {
    final s = ConnectivityService(
      changes: () => link.stream,
      check: () async => now,
      internetProbe: () async => internet,
      probe: () async => backend,
      retryDelay: (_) => const Duration(milliseconds: 5),
      confirmDelay: const Duration(milliseconds: 5),
    );
    addTearDown(s.stop);
    return s;
  }

  setUp(() {
    link = StreamController<List<ConnectivityResult>>.broadcast();
    now = [ConnectivityResult.wifi];
    internet = InternetCheck.yes;
    backend = 40;
  });
  tearDown(() => link.close());

  test('healthy start is reachable and fires no events', () async {
    final svc = make();
    final events = <NetEvent>[];
    svc.events.listen(events.add);
    await svc.start();
    expect(svc.current.reachable, isTrue);
    expect(svc.current.offline, isFalse);
    expect(events, isEmpty);
  });

  test('one failed probe is not offline, two are', () async {
    internet = InternetCheck.no;
    backend = null;
    final svc = make();
    await svc.start();
    expect(svc.current.offline, isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(svc.current.offline, isTrue);
  });

  test('outage: lost, no flicker while the link is back but dead, then restored once', () async {
    final svc = make();
    final events = <NetEvent>[];
    svc.events.listen(events.add);
    await svc.start();

    link.add([ConnectivityResult.none]);
    await pumpEventQueue();
    expect(svc.current.offline, isTrue);

    internet = InternetCheck.no; // Wi-Fi is back, but has no internet
    link.add([ConnectivityResult.wifi]);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(svc.current.offline, isTrue);

    internet = InternetCheck.yes;
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(svc.current.reachable, isTrue);
    expect(events, [NetEvent.lost, NetEvent.restored]);
  });

  test('server down with internet up is serverDown, not offline', () async {
    backend = null;
    final svc = make();
    await svc.start();
    expect(svc.current.offline, isFalse);
    expect(svc.current.serverDown, isTrue);
    expect(svc.current.validated, isFalse);
    expect(svc.current.status, NetStatus.serverDown);
  });

  test('captive portal is offline with its own status', () async {
    internet = InternetCheck.captive;
    final svc = make();
    await svc.start();
    expect(svc.current.status, NetStatus.captivePortal);
  });

  test('cellular level needs two agreeing readings', () async {
    now = [ConnectivityResult.mobile];
    final svc = make();
    await svc.start();
    svc.reportCellularLevel(3);
    expect(svc.current.cellularLevel, 3);
    svc.reportCellularLevel(1);
    expect(svc.current.cellularLevel, 3);
    svc.reportCellularLevel(1);
    expect(svc.current.cellularLevel, 1);
  });

  test('forced offline makes the server unusable and fires lost, then restored', () async {
    final svc = make();
    final events = <NetEvent>[];
    svc.events.listen(events.add);
    await svc.start();
    expect(svc.current.serverUsable, isTrue);

    svc.forcedOffline = true;
    expect(svc.forcedOffline, isTrue);
    expect(svc.current.serverUsable, isFalse);
    expect(svc.current.offline, isTrue);

    svc.forcedOffline = false;
    expect(svc.current.serverUsable, isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(events, [NetEvent.lost, NetEvent.restored]);
  });

  test('network changes while forced offline stay hidden until it is switched off', () async {
    final svc = make();
    await svc.start();
    svc.forcedOffline = true;
    now = [ConnectivityResult.mobile];
    link.add(now);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(svc.current.offline, isTrue);
    svc.forcedOffline = false;
    expect(svc.current.offline, isFalse);
    expect(svc.current.transport, Transport.cellular);
  });
}
