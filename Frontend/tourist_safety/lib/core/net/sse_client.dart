import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'backoff.dart';
import 'connectivity_service.dart';
import 'sse_parser.dart';

export 'sse_parser.dart' show SseEvent;

enum SseStatus { waitingForNetwork, connecting, open, backingOff, unauthorized, closed }

typedef SseHeaders = Future<Map<String, String>> Function();

/// A server-sent-events connection that stays up by itself:
/// - waits for the network instead of retrying while offline (no wake-ups, no battery);
/// - reconnects with backoff (2 s -> 60 s, jittered) after errors or a server close;
/// - drops a connection that has been silent for [idleTimeout] (the server pings every 15-30 s);
/// - sends `Last-Event-ID` when the server uses event ids;
/// - stops on 401/403 and reports [SseStatus.unauthorized].
class SseClient {
  SseClient({
    NetState Function()? currentNet,
    Stream<NetState>? netStates,
    http.Client Function()? clientFactory,
    Backoff? backoff,
    Future<void> Function(Duration)? delay,
    this.idleTimeout = const Duration(seconds: 75),
    this.connectTimeout = const Duration(seconds: 20),
  })  : _currentNet = currentNet ?? (() => ConnectivityService.instance.current),
        _netStates = netStates ?? ConnectivityService.instance.states,
        _clientFactory = clientFactory ?? _dedicatedClient,
        _backoff = backoff ?? Backoff(),
        _delay = delay ?? ((d) => Future<void>.delayed(d));

  /// SSE needs its own socket: closing the client is how a stream is aborted, and it must not
  /// share the app client's pool or timeouts (see saarthi_http_client.dart).
  static http.Client _dedicatedClient() => IOClient(
        HttpClient()
          ..connectionTimeout = const Duration(seconds: 10)
          ..idleTimeout = const Duration(seconds: 5),
      );

  final NetState Function() _currentNet;
  final Stream<NetState> _netStates;
  final http.Client Function() _clientFactory;
  final Backoff _backoff;
  final Future<void> Function(Duration) _delay;
  final Duration idleTimeout;
  final Duration connectTimeout;

  /// Opens [url] when listened to; cancelling the subscription closes it for good.
  /// [headers] is called before every (re)connect, so it can return a fresh token.
  Stream<SseEvent> connect(Uri url, {required SseHeaders headers, void Function(SseStatus)? onStatus}) {
    late final StreamController<SseEvent> out;
    var cancelled = false;
    var finished = false; // the loop ended by itself (e.g. 401), not by the listener
    http.Client? active;
    StreamSubscription<NetState>? netSub;
    final waiters = <(bool Function(NetState), Completer<void>)>[];

    void status(SseStatus s) {
      if (!cancelled) onStatus?.call(s);
    }

    Future<void> waitFor(bool Function(NetState) test) {
      final done = Completer<void>();
      waiters.add((test, done));
      return done.future;
    }

    void wakeAll() {
      for (final (_, done) in waiters) {
        if (!done.isCompleted) done.complete();
      }
      waiters.clear();
    }

    void onNet(NetState s) {
      if (!s.online) active?.close(); // abort a connection on a dead link right away
      waiters.removeWhere((w) {
        if (!w.$1(s)) return false;
        if (!w.$2.isCompleted) w.$2.complete();
        return true;
      });
    }

    Future<void> run() async {
      String? lastId;
      while (!cancelled) {
        if (!_currentNet().online) {
          status(SseStatus.waitingForNetwork);
          await waitFor((s) => s.online);
          _backoff.reset();
          continue;
        }

        status(SseStatus.connecting);
        final client = _clientFactory();
        active = client;
        try {
          final request = http.Request('GET', url)
            ..headers.addAll(await headers())
            ..headers['Accept'] = 'text/event-stream'
            ..headers['Cache-Control'] = 'no-cache';
          if (lastId != null) request.headers['Last-Event-ID'] = lastId;
          final response = await client.send(request).timeout(connectTimeout);
          if (cancelled) break;
          if (response.statusCode == 401 || response.statusCode == 403) {
            status(SseStatus.unauthorized);
            break;
          }
          if (response.statusCode != 200) {
            throw http.ClientException('HTTP ${response.statusCode}', url);
          }
          status(SseStatus.open);
          _backoff.reset();
          final events = response.stream
              .timeout(idleTimeout)
              .cast<List<int>>()
              .transform(utf8.decoder)
              .transform(const SseParser());
          await for (final event in events) {
            if (cancelled) break;
            if (event.id != null) lastId = event.id;
            out.add(event);
          }
        } catch (e) {
          if (kDebugMode && !cancelled) debugPrint('[sse] ${url.path}: $e');
        } finally {
          client.close();
          if (identical(active, client)) active = null;
        }
        if (cancelled) break;
        if (!_currentNet().online) continue; // wait for the network, no timer

        status(SseStatus.backingOff);
        await Future.any<void>([
          _delay(_backoff.next()),
          waitFor((s) => !s.online),
          waitFor((s) => s.reachable),
        ]);
      }
      finished = true;
      if (!out.isClosed) await out.close();
    }

    out = StreamController<SseEvent>(
      onListen: () {
        netSub = _netStates.listen(onNet);
        unawaited(run());
      },
      onCancel: () async {
        if (!finished) onStatus?.call(SseStatus.closed);
        cancelled = true;
        active?.close();
        wakeAll();
        await netSub?.cancel();
      },
    );
    return out.stream;
  }
}
