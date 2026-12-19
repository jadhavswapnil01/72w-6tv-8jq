import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/home/smart_actions.dart';

List<HomeActionKind> kinds(HomeSignals s) => [for (final a in homeActions(s)) a.kind];

void main() {
  group('with nothing to attend to', () {
    test('the everyday tools, and the latest group chat one tap away', () {
      final a = homeActions(const HomeSignals(hour: 16, latestGroup: (id: 'g-1', title: 'Goa trip')));
      expect([for (final x in a) x.kind], [
        HomeActionKind.call112,
        HomeActionKind.remindAtPlace,
        HomeActionKind.shareLocation,
        HomeActionKind.askSaarthi,
      ]);
      expect(homeActions(const HomeSignals(hour: 16, latestGroup: (id: 'g-1', title: 'Goa trip')), max: 5).last.target, 'g-1');
    });

    test('no group chat yet: the tools, with the place reminder always among them', () {
      expect(kinds(const HomeSignals(hour: 16)), [
        HomeActionKind.call112,
        HomeActionKind.remindAtPlace,
        HomeActionKind.shareLocation,
        HomeActionKind.askSaarthi,
      ]);
    });
  });

  group('the hour and the day change the tools', () {
    test('breakfast in the morning, dinner in the evening, lunch at noon', () {
      expect(contextActions(const HomeSignals(hour: 8)).map((a) => a.label), ['Find breakfast']);
      expect(contextActions(const HomeSignals(hour: 13)).map((a) => a.label), ['Find lunch']);
      expect(contextActions(const HomeSignals(hour: 19)).map((a) => a.label), ['Find dinner']);
    });

    test('late at night: walk me home, in place of a meal', () {
      expect(contextActions(const HomeSignals(hour: 23)).map((a) => a.kind), [HomeActionKind.walkHome]);
    });

    test('a planned day adds today\'s plan; the place reminder stays', () {
      final k = kinds(const HomeSignals(hour: 8, tripToday: true));
      expect(k, [HomeActionKind.call112, HomeActionKind.remindAtPlace, HomeActionKind.eatNearby, HomeActionKind.tripToday]);
    });
  });

  group('messages', () {
    test('one person wrote: reply to them, with how many', () {
      final a = homeActions(const HomeSignals(unread: [(id: 'd-1', title: 'Ravi Kumar', count: 2, group: false)])).first;
      expect(a.kind, HomeActionKind.replyChat);
      expect(a.label, 'Reply to Ravi');
      expect(a.target, 'd-1');
      expect(a.badge, 2);
    });

    test('one group has news: open that group', () {
      final a = homeActions(const HomeSignals(unread: [(id: 'g-1', title: 'Goa trip', count: 5, group: true)])).first;
      expect(a.label, 'Goa trip');
      expect(a.target, 'g-1');
    });

    test('several conversations: all messages, counted together', () {
      final a = homeActions(const HomeSignals(unread: [
        (id: 'd-1', title: 'Ravi', count: 2, group: false),
        (id: 'g-1', title: 'Goa trip', count: 3, group: true),
      ])).first;
      expect(a.kind, HomeActionKind.openMessages);
      expect(a.label, 'New messages');
      expect(a.badge, 5);
    });

    test('a group with news is not offered twice', () {
      final k = kinds(const HomeSignals(
        unread: [(id: 'g-1', title: 'Goa trip', count: 1, group: true)],
        latestGroup: (id: 'g-1', title: 'Goa trip'),
      ));
      expect(k.where((x) => x == HomeActionKind.replyChat || x == HomeActionKind.groupChat), [HomeActionKind.replyChat]);
    });
  });

  group('emergencies come first', () {
    test('your own SOS, then someone nearby, then danger, then messages', () {
      final k = kinds(const HomeSignals(
        sosOn: true,
        nearbySos: [(sid: 'a1b2c3d4', name: 'Meera')],
        dangerAlerts: [(id: '7', title: 'Flood warning')],
        unread: [(id: 'd-1', title: 'Ravi', count: 1, group: false)],
      ));
      expect(k.take(3), [HomeActionKind.sosActive, HomeActionKind.sosNearby, HomeActionKind.dangerAlert]);
    });

    test('in an emergency, Call 112 keeps its place', () {
      final k = kinds(const HomeSignals(
        sosOn: true,
        nearbySos: [(sid: 'a1b2c3d4', name: 'Meera')],
        dangerAlerts: [(id: '7', title: 'Flood warning')],
        unread: [(id: 'd-1', title: 'Ravi', count: 1, group: false)],
        locationOn: false,
      ));
      expect(k, hasLength(4));
      expect(k.last, HomeActionKind.call112);
    });

    test('one SOS nearby names who needs help and opens it', () {
      final a = homeActions(const HomeSignals(nearbySos: [(sid: 'a1b2c3d4', name: 'Meera Shah')])).first;
      expect(a.label, 'Help Meera');
      expect(a.target, 'a1b2c3d4');
      expect(a.urgent, isTrue);
    });

    test('several SOS nearby: the list, counted', () {
      final a = homeActions(const HomeSignals(nearbySos: [(sid: 'a', name: null), (sid: 'b', name: 'Meera')])).first;
      expect(a.label, 'SOS nearby');
      expect(a.target, isNull);
      expect(a.badge, 2);
    });

    test('one danger alert opens it; several open the map', () {
      expect(homeActions(const HomeSignals(dangerAlerts: [(id: '7', title: 'Flood')])).first.target, '7');
      final many = homeActions(const HomeSignals(dangerAlerts: [(id: '7', title: 'Flood'), (id: '8', title: 'Riot')])).first;
      expect(many.target, isNull);
      expect(many.badge, 2);
    });
  });

  test('what stops protection is offered as a fix, before the everyday tools', () {
    final k = kinds(const HomeSignals(locationOn: false, protectionOn: false, bluetoothOff: true));
    expect(k, [
      HomeActionKind.turnOnLocation,
      HomeActionKind.resumeProtection,
      HomeActionKind.turnOnBluetooth,
      HomeActionKind.call112,
    ]);
    expect(homeActions(const HomeSignals(locationOn: false)).first.attention, isTrue);
  });

  test('the everyday tools ask for no attention', () {
    expect(homeActions(const HomeSignals()).any((a) => a.attention), isFalse);
  });
}
