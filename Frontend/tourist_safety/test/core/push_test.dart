import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/core/notifications/notification_dispatcher.dart';
import 'package:tourist_safety/core/push/fcm_token_sync.dart';
import 'package:tourist_safety/core/push/push_channels.dart';

class _MemStore implements StringStore {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

void main() {
  group('PushChannels', () {
    test('push types map to the same channels the backend uses', () {
      expect(PushChannels.forType('group_sos'), 'saarthi_sos');
      expect(PushChannels.forType('mesh_sos'), 'saarthi_sos');
      for (final t in ['sos_resolved', 'rendezvous', 'geofence_alert', 'authority_alert']) {
        expect(PushChannels.forType(t), 'saarthi_alerts', reason: t);
      }
      expect(PushChannels.forType('chat'), 'saarthi_chat');
      expect(PushChannels.forType(null), 'saarthi_general');
      expect(PushChannels.forType('something_new'), 'saarthi_general');
    });

    test('channel set follows D6 importances', () {
      final byId = {for (final c in PushChannels.all) c.id: c};
      expect(byId.keys, containsAll(['saarthi_guardian', 'saarthi_sos', 'saarthi_alerts', 'saarthi_chat', 'saarthi_downloads', 'saarthi_general']));
      expect(byId['saarthi_sos']!.importance, ChannelImportance.high);
      expect(byId['saarthi_sos']!.alarm, isTrue);
      expect(byId['saarthi_alerts']!.importance, ChannelImportance.high);
      expect(byId['saarthi_chat']!.importance, ChannelImportance.high);
      expect(byId['saarthi_guardian']!.importance, ChannelImportance.low);
      expect(byId['saarthi_downloads']!.importance, ChannelImportance.normal);
      expect(byId['saarthi_general']!.importance, ChannelImportance.normal);
    });

    test('an explicit Android channel id from the push wins over the type', () {
      expect(PushChannels.resolve(androidChannelId: 'saarthi_chat', type: 'group_sos'), 'saarthi_chat');
      expect(PushChannels.resolve(androidChannelId: null, type: 'group_sos'), 'saarthi_sos');
      expect(PushChannels.resolve(androidChannelId: 'unknown_channel', type: 'chat'), 'saarthi_chat');
    });
  });

  group('FcmTokenSync', () {
    late _MemStore store;
    late List<String> uploads;
    late StreamController<String> refresh;
    String? token;
    var failNext = false;

    FcmTokenSync make() => FcmTokenSync(
          getToken: () async => token,
          tokenRefresh: refresh.stream,
          upload: (t) async {
            if (failNext) {
              failNext = false;
              throw Exception('offline');
            }
            uploads.add(t);
          },
          store: store,
        );

    setUp(() {
      store = _MemStore();
      uploads = [];
      refresh = StreamController<String>.broadcast();
      token = 'tok-1';
      failNext = false;
    });

    test('uploads the current token once per user', () async {
      await make().start('user-a');
      await make().start('user-a');
      expect(uploads, ['tok-1']);
    });

    test('uploads again for a different user or a new token', () async {
      await make().start('user-a');
      await make().start('user-b');
      token = 'tok-2';
      await make().start('user-b');
      expect(uploads, ['tok-1', 'tok-1', 'tok-2']);
    });

    test('a failed upload is retried on the next start', () async {
      failNext = true;
      await make().start('user-a');
      expect(uploads, isEmpty);
      await make().start('user-a');
      expect(uploads, ['tok-1']);
    });

    test('refreshed tokens are uploaded while running, not after stop', () async {
      final sync = make();
      await sync.start('user-a');
      refresh.add('tok-9');
      await pumpEventQueue();
      expect(uploads, ['tok-1', 'tok-9']);
      await sync.stop();
      refresh.add('tok-10');
      await pumpEventQueue();
      expect(uploads, ['tok-1', 'tok-9']);
    });

    test('no token (no Play services) is not an error', () async {
      token = null;
      await make().start('user-a');
      expect(uploads, isEmpty);
    });
  });

  group('NotificationDispatcher', () {
    test('registered actions run; everything else opens its route', () {
      final routes = <String?>[];
      var stopped = 0;
      final d = NotificationDispatcher()..onAction('stop_setup', () => stopped++);
      d.setRouteHandler(routes.add);
      d.dispatch(actionId: 'stop_setup', payload: null);
      d.dispatch(actionId: null, payload: 'stop_setup');
      d.dispatch(actionId: null, payload: '/groups/g1');
      expect(stopped, 2);
      expect(routes, ['/groups/g1']);
    });

    test('routes tapped before the router is ready are delivered when it is', () {
      final routes = <String?>[];
      final d = NotificationDispatcher();
      d.dispatch(actionId: null, payload: '/chat/c1');
      expect(routes, isEmpty);
      d.setRouteHandler(routes.add);
      expect(routes, ['/chat/c1']);
    });
  });
}
