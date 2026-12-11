// lib/core/net/connectivity_service.dart  -- FULL REPLACEMENT
//
// ONE source of network truth for the whole app. It keeps four things apart:
//
//   link      the phone has a network (Wi-Fi, mobile, ...)          <- connectivity_plus
//   internet  that link really reaches the internet (not a dead Wi-Fi / captive portal)
//   backend   the Saarthi server answers (ngrok tunnel up, no 5xx)
//   quality   RTT / signal, smoothed, so nothing decides on one noisy sample
//
// "Offline" (the chip, the AI router going local, chat going BLE-only) now means NO INTERNET.
// A dead server with a working internet is `serverDown`, a different state with a different chip.
import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import '../../services/api_service.dart';
import 'backoff.dart';

enum Transport { none, wifi, cellular, ethernet, vpn, other }

/// Three-valued truth: we do not claim "no" until we have checked.
enum Reach { unknown, yes, no }

/// What the UI shows.
enum NetStatus { online, serverDown, captivePortal, offline }

enum NetQuality { none, poor, fair, good }

/// [lost]: internet or server went away. [restored]: everything works again after a [lost]
/// (fires once per outage, never at a normal start-up). Screens reload on [restored].
enum NetEvent { lost, restored }

enum InternetCheck { yes, no, captive }

NetQuality _worse(NetQuality a, NetQuality b) => a.index <= b.index ? a : b;

/// What the app knows about the network right now. Immutable; compare with ==.
/// [backendRttMs]/[backendRttAt] are NOT part of == (they change on every sample);
/// [quality], which is derived from them, is.
@immutable
class NetState {
  const NetState({
    required this.online,
    required this.transport,
    this.internet = Reach.unknown,
    this.backend = Reach.unknown,
    this.captivePortal = false,
    this.cellularLevel,
    this.backendRttMs,
    this.backendRttAt,
  });

  /// Optimistic start: link up, nothing known to be wrong, so no "Offline" flash.
  static const initial = NetState(online: true, transport: Transport.other);

  /// The device has a network link. (Kept under its old name.)
  final bool online;
  final Transport transport;

  /// The link really reaches the internet.
  final Reach internet;

  /// The Saarthi server answers.
  final Reach backend;

  /// Wi-Fi that wants a sign-in page first.
  final bool captivePortal;

  /// Mobile signal 0-4 (null when unknown / not on mobile). Debounced, see [ConnectivityService.reportCellularLevel].
  final int? cellularLevel;

  /// Smoothed server round trip in ms, and when it was last measured.
  final int? backendRttMs;
  final DateTime? backendRttAt;

  /// NO INTERNET: no link, or a link that is confirmed dead. Unknown counts as online.
  bool get offline => !online || internet == Reach.no;

  /// Internet works but the Saarthi server does not answer.
  bool get serverDown => !offline && backend == Reach.no;

  /// Cloud features (AI router, sync, chat over the server) may be tried.
  bool get serverUsable => !offline && backend != Reach.no;

  /// Old name of [serverUsable].
  bool get validated => serverUsable;

  /// Everything confirmed working.
  bool get reachable => online && internet == Reach.yes && backend == Reach.yes;

  NetStatus get status {
    if (offline && captivePortal) return NetStatus.captivePortal;
    if (offline) return NetStatus.offline;
    if (serverDown) return NetStatus.serverDown;
    return NetStatus.online;
  }

  bool rttFresh([Duration maxAge = const Duration(minutes: 2)]) =>
      backendRttAt != null && DateTime.now().difference(backendRttAt!) <= maxAge;

  /// Coarse quality for transport decisions (chat Wi-Fi/BLE choice, AI cloud/local).
  NetQuality get quality {
    if (offline) return NetQuality.none;
    var q = NetQuality.good;
    final rtt = backendRttMs;
    if (rtt != null && rttFresh()) {
      q = _worse(q, rtt > 1500 ? NetQuality.poor : (rtt > 600 ? NetQuality.fair : NetQuality.good));
    }
    final level = cellularLevel;
    if (transport == Transport.cellular && level != null) {
      q = _worse(q, level <= 1 ? NetQuality.poor : (level == 2 ? NetQuality.fair : NetQuality.good));
    }
    return q;
  }

  NetState copyWith({
    bool? online,
    Transport? transport,
    Reach? internet,
    Reach? backend,
    bool? captivePortal,
    int? cellularLevel,
    bool clearCellular = false,
    int? backendRttMs,
    DateTime? backendRttAt,
  }) =>
      NetState(
        online: online ?? this.online,
        transport: transport ?? this.transport,
        internet: internet ?? this.internet,
        backend: backend ?? this.backend,
        captivePortal: captivePortal ?? this.captivePortal,
        cellularLevel: clearCellular ? null : (cellularLevel ?? this.cellularLevel),
        backendRttMs: backendRttMs ?? this.backendRttMs,
        backendRttAt: backendRttAt ?? this.backendRttAt,
      );

  @override
  bool operator ==(Object other) =>
      other is NetState &&
      other.online == online &&
      other.transport == transport &&
      other.internet == internet &&
      other.backend == backend &&
      other.captivePortal == captivePortal &&
      other.cellularLevel == cellularLevel &&
      other.quality == quality;

  @override
  int get hashCode => Object.hash(online, transport, internet, backend, captivePortal, cellularLevel, quality);

  @override
  String toString() =>
      'NetState(link: $online, internet: ${internet.name}, backend: ${backend.name}, ${transport.name}'
      '${captivePortal ? ', portal' : ''}, rtt: $backendRttMs, cell: $cellularLevel)';
}

/// Returns the server round-trip in ms, or null when the server cannot be reached.
typedef BackendProbe = Future<int?> Function();
typedef InternetProbe = Future<InternetCheck> Function();

/// Link state (connectivity_plus) + internet check + server check, with hysteresis:
/// - link lost  -> offline at once (the OS says so);
/// - link back  -> stays offline until a probe confirms (no off/on/off flicker), probe fires immediately;
/// - one failed probe never flips "online" to "offline": a second one 1.2 s later must agree;
/// - nothing is probed while the app is in the background, or while everything is confirmed fine.
class ConnectivityService {
  ConnectivityService({
    Stream<List<ConnectivityResult>> Function()? changes,
    Future<List<ConnectivityResult>> Function()? check,
    BackendProbe? probe,
    InternetProbe? internetProbe,
    Duration Function(int attempt)? retryDelay,
    this.confirmDelay = const Duration(milliseconds: 1200),
    DateTime Function()? clock,
  })  : _changes = changes ?? (() => Connectivity().onConnectivityChanged),
        _check = check ?? (() => Connectivity().checkConnectivity()),
        _backendProbe = probe,
        _internetProbe = internetProbe,
        _retryDelay = retryDelay,
        _clock = clock ?? DateTime.now;

  static final ConnectivityService instance = ConnectivityService();

  /// Captive-portal aware: Android's own 204 endpoints (a portal answers 200/302 instead).
  static const _internetUrls = [
    'http://connectivitycheck.gstatic.com/generate_204',
    'http://cp.cloudflare.com/generate_204',
    'https://www.google.com/generate_204',
  ];

  final Stream<List<ConnectivityResult>> Function() _changes;
  final Future<List<ConnectivityResult>> Function() _check;
  final BackendProbe? _backendProbe;
  final InternetProbe? _internetProbe;
  final Duration Function(int attempt)? _retryDelay;
  final DateTime Function() _clock;
  final Duration confirmDelay;

  final Backoff _internetBackoff = Backoff(initial: const Duration(seconds: 1), max: const Duration(seconds: 15));
  final Backoff _backendBackoff = Backoff();
  final StreamController<NetState> _states = StreamController<NetState>.broadcast();
  final StreamController<NetEvent> _events = StreamController<NetEvent>.broadcast();

  /// Own client for probes: never the app client (which reports back into this service).
  late final IOClient _probeClient = IOClient(
    HttpClient()
      ..connectionTimeout = const Duration(seconds: 3)
      ..idleTimeout = const Duration(milliseconds: 500),
  );

  NetState _current = NetState.initial;
  StreamSubscription<List<ConnectivityResult>>? _sub;
  Future<void>? _checking;
  Future<void>? _backendChecking;
  Timer? _retry;
  Timer? _backendRetry;
  Timer? _soon;
  bool _foreground = true;
  bool _started = false;
  bool _again = false;
  bool _outage = false;
  int _internetFailures = 0;
  int? _pendingCell;
  DateTime? _lastOkAt;

  NetState get current => _forced ? _current.copyWith(internet: Reach.no, backend: Reach.no, captivePortal: false) : _current;

  bool _forced = false;

  /// Developer "Act offline" (spec §5.10): the app behaves as if there were no internet. The real
  /// state keeps updating underneath and shows again the moment this is switched off.
  bool get forcedOffline => _forced;

  set forcedOffline(bool on) {
    if (on == _forced) return;
    final before = current;
    _forced = on;
    _announce(before, current);
  }

  /// Emits when something that matters changed (not on every RTT sample).
  Stream<NetState> get states => _states.stream;

  /// [NetEvent.lost] / [NetEvent.restored], once per outage.
  Stream<NetEvent> get events => _events.stream;

  /// Fires whenever the network transitions from an outage back to online.
  Stream<void> get restored => events.where((e) => e == NetEvent.restored);

  static Transport transportOf(List<ConnectivityResult> results) {
    if (results.contains(ConnectivityResult.ethernet)) return Transport.ethernet;
    if (results.contains(ConnectivityResult.wifi)) return Transport.wifi;
    if (results.contains(ConnectivityResult.mobile)) return Transport.cellular;
    if (results.contains(ConnectivityResult.vpn)) return Transport.vpn;
    if (results.any((r) => r != ConnectivityResult.none)) return Transport.other;
    return Transport.none;
  }

  // ───────────────────────────── lifecycle ─────────────────────────────

  /// Safe to call many times. Start it in main(): the welcome / login screens need the truth too.
  Future<void> start() async {
    if (_started) return;
    _started = true;
    _sub = _changes().listen(_onLink, onError: (Object e) => debugPrint('[net] link stream: $e'));
    try {
      _applyLink(transportOf(await _check()));
    } catch (e) {
      debugPrint('[net] link check failed: $e');
    }
    if (_current.online) await recheck(force: true);
  }

  void stop() {
    _started = false;
    _cancelTimers();
    _sub?.cancel();
    _sub = null;
  }

  /// The app went to the background (false) or came back (true). Background: no probing at all.
  void setForeground(bool foreground) {
    if (_foreground == foreground) return;
    _foreground = foreground;
    if (!foreground) {
      _cancelTimers();
      return;
    }
    if (!_started) return;
    unawaited(_resume());
  }

  Future<void> _resume() async {
    try {
      _applyLink(transportOf(await _check())); // events may have been missed while paused
    } catch (_) {}
    final fresh = _lastOkAt != null && _clock().difference(_lastOkAt!) < const Duration(seconds: 30);
    if (_current.online && !(fresh && _current.reachable)) await recheck(force: true);
  }

  void _cancelTimers() {
    _retry?.cancel();
    _backendRetry?.cancel();
    _soon?.cancel();
  }

  // ───────────────────────────── reports from the app ─────────────────────────────

  /// The Saarthi server answered (any status). 502/503/504 or an ngrok tunnel error page
  /// means the server did NOT answer: that goes through a confirming probe.
  void reportBackendResponse({required int status, bool tunnelError = false}) {
    reportInternetEvidence();
    if (tunnelError || status == 502 || status == 503 || status == 504) {
      _recheckSoon();
    } else {
      _backendOk(null);
    }
  }

  /// A valid HTTPS answer from anywhere proves the internet works.
  void reportInternetEvidence() {
    if (!_current.online) return;
    if (_current.internet == Reach.yes && !_current.captivePortal) return;
    _internetFailures = 0;
    _internetBackoff.reset();
    _retry?.cancel();
    _lastOkAt = _clock();
    _set(_current.copyWith(internet: Reach.yes, captivePortal: false));
  }

  /// A request failed with a network error: check again soon (coalesced).
  void reportRequestFailure({required bool backend}) => _recheckSoon();

  /// Kept for existing callers (SSEManager): the server answered.
  void reportReachable({int? rttMs}) {
    reportInternetEvidence();
    _backendOk(rttMs);
  }

  /// Kept for existing callers (SSEManager): a request/stream to the server failed.
  Future<void> reportUnreachable() async {
    if (!_current.online) return;
    await recheck(force: true);
  }

  /// Kept for existing callers.
  Future<void> probeNow() => recheck(force: true);

  /// Mobile signal from the native core. Debounced: a changed level is applied only when two
  /// readings in a row agree, so one noisy sample never flips a transport decision.
  void reportCellularLevel(int? level) {
    if (level == _current.cellularLevel) {
      _pendingCell = null;
      return;
    }
    if (level == null || _current.cellularLevel == null || _pendingCell == level) {
      _pendingCell = null;
      _set(_current.copyWith(cellularLevel: level, clearCellular: level == null));
    } else {
      _pendingCell = level;
    }
  }

  /// Fresh server round trip for transport decisions. Cached for [maxAge]; measures only when
  /// the cache is older (no polling anywhere).
  Future<int?> measureRtt({Duration maxAge = const Duration(seconds: 20)}) async {
    final at = _current.backendRttAt;
    if (at != null && _current.backendRttMs != null && _clock().difference(at) <= maxAge) {
      return _current.backendRttMs;
    }
    if (_current.offline) return null;
    await _checkBackend();
    return _current.backendRttMs;
  }

  // ───────────────────────────── checking ─────────────────────────────

  /// Checks internet, then the server. One at a time; [force] re-runs once more if a check is in flight.
  Future<void> recheck({bool force = false}) {
    if (!_started) return Future.value();
    final running = _checking;
    if (running != null) {
      if (force) _again = true;
      return running;
    }
    return _checking = _runCheck().whenComplete(() => _checking = null);
  }

  Future<void> _runCheck() async {
    do {
      _again = false;
      if (!_current.online) return;
      final internetOk = await _checkInternetOnce();
      if (!_current.online) return;
      if (!internetOk) {
        _scheduleRetry();
        continue;
      }
      await _checkBackend();
    } while (_again);
  }

  Future<bool> _checkInternetOnce() async {
    InternetCheck result;
    try {
      result = await (_internetProbe ?? _defaultInternetProbe)();
    } catch (_) {
      result = InternetCheck.no;
    }
    if (!_current.online) return false;
    switch (result) {
      case InternetCheck.yes:
        _internetFailures = 0;
        _internetBackoff.reset();
        _retry?.cancel();
        _lastOkAt = _clock();
        _set(_current.copyWith(internet: Reach.yes, captivePortal: false));
        return true;
      case InternetCheck.captive:
        _internetFailures = 2;
        _set(_current.copyWith(internet: Reach.no, captivePortal: true));
        return false;
      case InternetCheck.no:
        _internetFailures++;
        final alreadyDown = _current.internet == Reach.no;
        if (!alreadyDown && _internetFailures < 2) return false; // first miss: not offline yet
        if (!alreadyDown) {
          // Last resort before declaring offline: Saarthi itself answering proves the internet.
          final rtt = await _callBackendProbe();
          if (!_current.online) return false;
          if (rtt != null) {
            _internetFailures = 0;
            _lastOkAt = _clock();
            _set(_current.copyWith(internet: Reach.yes, captivePortal: false));
            _backendOk(rtt);
            return true;
          }
        }
        _set(_current.copyWith(internet: Reach.no, captivePortal: false));
        return false;
    }
  }

  Future<void> _checkBackend() => _backendChecking ??= _doCheckBackend().whenComplete(() => _backendChecking = null);

  Future<void> _doCheckBackend() async {
    if (!_current.online || _current.internet == Reach.no) return;
    final rtt = await _callBackendProbe();
    if (!_current.online || _current.internet == Reach.no) return;
    if (rtt != null) {
      reportInternetEvidence();
      _backendOk(rtt);
    } else {
      _set(_current.copyWith(backend: Reach.no));
      _scheduleBackendRetry();
    }
  }

  void _backendOk(int? rttMs) {
    _backendRetry?.cancel();
    _backendBackoff.reset();
    var next = _current.copyWith(backend: Reach.yes);
    if (rttMs != null) {
      final now = _clock();
      final prev = _current.backendRttMs;
      final at = _current.backendRttAt;
      final fresh = prev != null && at != null && now.difference(at) < const Duration(minutes: 2);
      next = next.copyWith(backendRttMs: fresh ? (prev * 0.6 + rttMs * 0.4).round() : rttMs, backendRttAt: now);
    }
    _set(next);
  }

  void _recheckSoon() {
    if (!_started || !_foreground) return;
    _soon?.cancel();
    _soon = Timer(const Duration(milliseconds: 400), () => unawaited(recheck(force: true)));
  }

  void _scheduleRetry() {
    _retry?.cancel();
    if (!_foreground || !_started || !_current.online) return;
    final Duration delay;
    if (_internetFailures == 1 && _current.internet != Reach.no) {
      delay = confirmDelay; // confirm a first miss quickly
    } else {
      delay = _retryDelay?.call(_internetBackoff.attempt) ?? _internetBackoff.next();
    }
    _retry = Timer(delay, () => unawaited(recheck()));
  }

  void _scheduleBackendRetry() {
    _backendRetry?.cancel();
    if (!_foreground || !_started || _current.offline) return;
    final delay = _retryDelay?.call(_backendBackoff.attempt) ?? _backendBackoff.next();
    _backendRetry = Timer(delay, () {
      if (!_current.offline && _current.backend != Reach.yes) unawaited(_checkBackend());
    });
  }

  // ───────────────────────────── link ─────────────────────────────

  void _onLink(List<ConnectivityResult> results) {
    final transport = transportOf(results);
    final changed = transport != _current.transport || !_current.online;
    _applyLink(transport);
    if (transport != Transport.none && changed && _foreground) {
      _internetBackoff.reset();
      unawaited(recheck(force: true));
    }
  }

  void _applyLink(Transport transport) {
    if (transport == Transport.none) {
      _cancelTimers();
      _internetFailures = 0;
      _internetBackoff.reset();
      _backendBackoff.reset();
      _set(_current.copyWith(online: false, transport: Transport.none, internet: Reach.no, captivePortal: false, clearCellular: true));
    } else {
      // Link back: `internet` stays as it was ("no" stays "no") until a probe confirms, so the
      // UI never goes offline -> online -> offline on a Wi-Fi that has no internet.
      _set(_current.copyWith(online: true, transport: transport, clearCellular: transport != Transport.cellular));
    }
  }

  void _set(NetState next) {
    final before = current;
    _current = next; // always keep the newest numbers (RTT) even when nothing is emitted
    _announce(before, current);
  }

  void _announce(NetState before, NetState next) {
    if (next == before) return;
    if (kDebugMode) debugPrint('[net] $next${_forced ? ' (act offline)' : ''}');
    if (next.offline || next.serverDown) {
      if (!_outage) {
        _outage = true;
        _emit(NetEvent.lost);
      }
    } else if (_outage && next.reachable) {
      _outage = false;
      _emit(NetEvent.restored);
    }
    if (!_states.isClosed) _states.add(next);
  }

  void _emit(NetEvent e) {
    if (!_events.isClosed) _events.add(e);
  }

  // ───────────────────────────── default probes ─────────────────────────────

  Future<int?> _callBackendProbe() async {
    try {
      return await (_backendProbe ?? _defaultBackendProbe)();
    } catch (_) {
      return null;
    }
  }

  /// GET <api>/ : static JSON, no database. An ngrok "tunnel offline" page is NOT success.
  Future<int?> _defaultBackendProbe() async {
    final watch = Stopwatch()..start();
    try {
      final request = http.Request('GET', Uri.parse('${ApiService().baseUrl}/'))
        ..headers.addAll(const {'ngrok-skip-browser-warning': 'true', 'Accept': 'application/json'});
      final res = await _probeClient.send(request).timeout(const Duration(seconds: 6));
      await res.stream.drain<void>();
      final tunnelError = res.headers.containsKey('ngrok-error-code');
      return !tunnelError && res.statusCode >= 200 && res.statusCode < 300 ? watch.elapsedMilliseconds : null;
    } catch (_) {
      return null;
    }
  }

  /// All endpoints at once: the first 204 wins; answers that are not 204 mean a captive portal.
  Future<InternetCheck> _defaultInternetProbe() {
    final done = Completer<InternetCheck>();
    var pending = _internetUrls.length;
    var sawAnswer = false;
    for (final url in _internetUrls) {
      unawaited(_hit(url).then((code) {
        if (done.isCompleted) return;
        if (code == 204) {
          done.complete(InternetCheck.yes);
          return;
        }
        if (code != null) sawAnswer = true;
        if (--pending == 0) done.complete(sawAnswer ? InternetCheck.captive : InternetCheck.no);
      }));
    }
    return done.future;
  }

  Future<int?> _hit(String url) async {
    try {
      final request = http.Request('GET', Uri.parse(url))..followRedirects = false;
      final res = await _probeClient.send(request).timeout(const Duration(seconds: 3));
      await res.stream.drain<void>();
      return res.statusCode;
    } catch (_) {
      return null;
    }
  }
}
