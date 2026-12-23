// lib/core/net/saarthi_http_client.dart  -- NEW FILE
//
// One shared, pooled HTTP client for the whole app. Installed ONCE in main() with
// `runWithClient`, so every existing `http.get/post/put/delete`, `http.Client()` and
// `MultipartRequest.send()` in the code base (ApiService, MedicalService, ChatService, ...)
// uses it without being edited. It gives them:
//   * timeouts (none existed): 20 s GET, 30 s write, 120 s multipart, 10 s for /alerts/sos,
//     shorter while the phone is known to be offline; override per call with [kTimeoutHeader];
//   * a stalled-body guard (30 s without a byte);
//   * one retry for idempotent GETs (network error, 503/504);
//   * reachability reporting to [ConnectivityService] (server answered / tunnel down / network error);
//   * connection reset on Wi-Fi <-> mobile switches (no hanging on dead pooled sockets).
//
// close() is a no-op: `http.get(...)` closes the client after every call, this one lives for the app.
// NOT used for SSE (SseClient builds its own IOClient: closing is how a stream is aborted).
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import '../../services/api_service.dart';
import '../session/session_guard.dart';
import 'connectivity_service.dart';

/// Per-request timeout override in seconds, e.g. `headers[kTimeoutHeader] = '90'` for a slow AI call.
/// Removed before the request is sent.
const kTimeoutHeader = 'x-saarthi-timeout';

class SaarthiHttpClient extends http.BaseClient {
  SaarthiHttpClient({ConnectivityService? net, Uri Function()? backend, http.Client? inner})
      : _net = net ?? ConnectivityService.instance,
        _backend = backend ?? (() => Uri.parse(ApiService().baseUrl)) {
    if (inner != null) {
      _io = inner;
    } else {
      _http = _newHttp();
      _io = IOClient(_http);
    }
    _lastTransport = _net.current.transport;
    _lastOnline = _net.current.online;
    _sub = _net.states.listen(_onNet);
  }

  /// "3.3.0+330", set once the app runs. Our own server notes it beside what it answered.
  static String? app;

  final ConnectivityService _net;
  final Uri Function() _backend;
  late http.Client _io;
  HttpClient? _http;
  StreamSubscription<NetState>? _sub;
  Transport? _lastTransport;
  bool? _lastOnline;
  final math.Random _random = math.Random();

  static HttpClient _newHttp() => HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..idleTimeout = const Duration(seconds: 20)
    ..maxConnectionsPerHost = 6;

  /// Wi-Fi <-> mobile or link back: pooled sockets are dead. In-flight requests finish on the
  /// old pool (close(force: false)); new ones use a fresh one.
  void _onNet(NetState s) {
    final changed = s.transport != _lastTransport || (_lastOnline == false && s.online);
    _lastTransport = s.transport;
    _lastOnline = s.online;
    final old = _http;
    if (!changed || old == null) return;
    _http = _newHttp();
    _io = IOClient(_http!);
    old.close(force: false);
  }

  bool _isBackend(Uri url) => url.host == _backend().host;

  Duration _timeoutFor(http.BaseRequest r) {
    final custom = int.tryParse(r.headers.remove(kTimeoutHeader) ?? '');
    Duration d;
    if (custom != null) {
      d = Duration(seconds: custom);
    } else if (r is http.MultipartRequest) {
      d = const Duration(seconds: 120);
    } else if (r.url.path.endsWith('/alerts/sos')) {
      d = const Duration(seconds: 10);
    } else if (r.method == 'GET' || r.method == 'HEAD') {
      d = const Duration(seconds: 20);
    } else {
      d = const Duration(seconds: 30);
    }
    final s = _net.current;
    if (!s.online) return d < const Duration(seconds: 4) ? d : const Duration(seconds: 4);
    if (s.offline) return d < const Duration(seconds: 8) ? d : const Duration(seconds: 8);
    return d;
  }

  static bool _isNetworkError(Object e) => e is TimeoutException || e is IOException || e is http.ClientException;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final backend = _isBackend(request.url);
    // Developer "Act offline" (spec §5.10): the Saarthi server is unreachable, exactly as without internet.
    if (backend && _net.forcedOffline) throw const SocketException('Act offline');
    if (backend && app != null) request.headers['X-Saarthi-App'] = app!;
    final timeout = _timeoutFor(request);
    final retryable = request is http.Request && (request.method == 'GET' || request.method == 'HEAD');
    var attempt = 0;
    while (true) {
      try {
        final outgoing = attempt == 0 ? request : _copy(request as http.Request);
        final response = await _io.send(outgoing).timeout(timeout);
        final tunnelError = response.headers.containsKey('ngrok-error-code');
        if (backend) {
          _net.reportBackendResponse(status: response.statusCode, tunnelError: tunnelError);
          if (response.statusCode == 401 && !tunnelError && request.headers.containsKey('Authorization')) {
            // The server rejected our token: the guard asks once more and signs out only on a real "no".
            SessionGuard.instance.onUnauthorized(gone: response.headers['x-saarthi-session'] == 'gone');
          }
        } else if (request.url.scheme == 'https') {
          _net.reportInternetEvidence();
        }
        final transient = !tunnelError && (response.statusCode == 503 || response.statusCode == 504);
        if (retryable && attempt == 0 && transient) {
          await response.stream.drain<void>().catchError((Object _) {});
          attempt++;
          await _pause();
          continue;
        }
        return _guardBody(response);
      } on Object catch (e) {
        if (!_isNetworkError(e)) rethrow;
        _net.reportRequestFailure(backend: backend);
        if (retryable && attempt == 0 && _net.current.online) {
          attempt++;
          await _pause();
          continue;
        }
        rethrow;
      }
    }
  }

  Future<void> _pause() => Future<void>.delayed(Duration(milliseconds: 300 + _random.nextInt(400)));

  static http.Request _copy(http.Request r) => http.Request(r.method, r.url)
    ..headers.addAll(r.headers)
    ..bodyBytes = r.bodyBytes
    ..followRedirects = r.followRedirects
    ..maxRedirects = r.maxRedirects
    ..persistentConnection = r.persistentConnection;

  /// A body that stops delivering bytes for 30 s fails instead of hanging forever.
  static http.StreamedResponse _guardBody(http.StreamedResponse r) => http.StreamedResponse(
        r.stream.timeout(const Duration(seconds: 30)),
        r.statusCode,
        contentLength: r.contentLength,
        request: r.request,
        headers: r.headers,
        isRedirect: r.isRedirect,
        persistentConnection: r.persistentConnection,
        reasonPhrase: r.reasonPhrase,
      );

  /// Callers (`http.get(...)`) close the client after every call; this one is shared.
  @override
  void close() {}

  /// For tests / app teardown only.
  void dispose() {
    _sub?.cancel();
    _http?.close(force: true);
    if (_http == null) _io.close();
    if (kDebugMode) debugPrint('[http] client disposed');
  }
}
