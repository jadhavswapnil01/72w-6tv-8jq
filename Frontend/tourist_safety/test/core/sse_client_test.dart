import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tourist_safety/core/net/backoff.dart';
import 'package:tourist_safety/core/net/connectivity_service.dart';
import 'package:tourist_safety/core/net/sse_client.dart';

const online = NetState(online: true, internet: Reach.yes, backend: Reach.yes, transport: Transport.wifi);
const offline = NetState(online: false, internet: Reach.no, backend: Reach.no, transport: Transport.none);

class _Net {
  _Net(this.current);
  NetState current;
  final controller = StreamController<NetState>.broadcast();
  void set(NetState s) {
    current = s;
    controller.add(s);
  }
}

http.StreamedResponse _sse(List<String> chunks, {int status = 200, bool keepOpen = false}) {
  final body = StreamController<List<int>>();
  for (final c in chunks) {
    body.add(utf8.encode(c));
  }
  if (!keepOpen) body.close();
  return http.StreamedResponse(body.stream, status);
}

void main() {
  late _Net net;
  late List<http.BaseRequest> requests;
  late List<Duration> waits;
  late List<SseStatus> statuses;

  SseClient client(Future<http.StreamedResponse> Function(http.BaseRequest) handler, {Duration? idle}) {
    return SseClient(
      currentNet: () => net.current,
      netStates: net.controller.stream,
      clientFactory: () => MockClient.streaming((req, _) {
        requests.add(req);
        return handler(req);
      }),
      backoff: Backoff(jitter: 0),
      delay: (d) async {
        waits.add(d);
        await Future<void>.delayed(Duration.zero); // yield like a real timer, without waiting
      },
      idleTimeout: idle ?? const Duration(seconds: 75),
    );
  }

  setUp(() {
    net = _Net(online);
    requests = [];
    waits = [];
    statuses = [];
  });

  test('delivers parsed events and sends SSE headers plus the caller headers', () async {
    final c = client((_) async => _sse(['event: connected\ndata: {}\n\nevent: group_sos\ndata: {"x":1}\n\n'], keepOpen: true));
    final events = await c
        .connect(Uri.parse('https://h/api/stream/tourist'),
            headers: () async => {'Authorization': 'Bearer t'}, onStatus: statuses.add)
        .take(2)
        .toList();
    expect(events.map((e) => e.event), ['connected', 'group_sos']);
    expect(requests.single.headers['Authorization'], 'Bearer t');
    expect(requests.single.headers['Accept'], 'text/event-stream');
    expect(statuses, containsAllInOrder([SseStatus.connecting, SseStatus.open]));
  });

  test('reconnects with backoff after the server closes, sending Last-Event-ID', () async {
    var n = 0;
    final c = client((_) async {
      n++;
      return n == 1 ? _sse(['id: 9\nevent: a\ndata: 1\n\n']) : _sse(['event: b\ndata: 2\n\n'], keepOpen: true);
    });
    final events = await c.connect(Uri.parse('https://h/s'), headers: () async => {}).take(2).toList();
    expect(events.map((e) => e.event), ['a', 'b']);
    expect(waits, [const Duration(seconds: 2)]);
    expect(requests[1].headers['Last-Event-ID'], '9');
  });

  test('waits for the network instead of retrying while offline', () async {
    net.current = offline;
    final c = client((_) async => _sse(['event: hello\ndata: 1\n\n'], keepOpen: true));
    final first = c.connect(Uri.parse('https://h/s'), headers: () async => {}, onStatus: statuses.add).first;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(requests, isEmpty);
    expect(statuses, [SseStatus.waitingForNetwork]);
    net.set(online);
    expect((await first).event, 'hello');
    expect(waits, isEmpty);
  });

  test('stops on 401 and reports unauthorized', () async {
    final c = client((_) async => _sse([], status: 401));
    final events = await c.connect(Uri.parse('https://h/s'), headers: () async => {}, onStatus: statuses.add).toList();
    expect(events, isEmpty);
    expect(requests, hasLength(1));
    expect(statuses.last, SseStatus.unauthorized);
  });

  test('a silent connection is dropped after the idle timeout and reopened', () async {
    var n = 0;
    final c = client((_) async {
      n++;
      return n == 1 ? _sse([], keepOpen: true) : _sse(['event: back\ndata: 1\n\n'], keepOpen: true);
    }, idle: const Duration(milliseconds: 50));
    final e = await c.connect(Uri.parse('https://h/s'), headers: () async => {}).first;
    expect(e.event, 'back');
    expect(requests, hasLength(2));
  });

  test('cancelling the subscription stops reconnecting', () async {
    final c = client((_) async => _sse(['event: a\ndata: 1\n\n']));
    final sub = c.connect(Uri.parse('https://h/s'), headers: () async => {}).listen((_) {});
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await sub.cancel();
    final count = requests.length;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(requests.length, count);
  });
}
