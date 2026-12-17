// lib/services/pending_ops_service.dart
//
// NEW FILE. A small persistent outbox for things the user did that must reach the server
// even if the phone is offline right now (leave/delete/update a group, itinerary sync,
// profile update ...). Rows live in the `pending_ops` table (see database_service patch).
//
// Rules:
//  * One row per (kind, key). Enqueuing again replaces it (or merges the payload).
//  * A handler returns done / retry / later / drop, or throws (classified by [classifyFailure]).
//  * `later` = no way through right now (offline): does not count as an attempt.
//  * `retry` = server trouble: counted, exponential back-off, gives up after maxAttempts.
//  * `drop`  = the server refused: the row is removed and onDropped tells the feature to undo
//    its optimistic change.
//  * Nothing runs unless a user is signed in; rows are wiped at sign-out.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener, AppLifecycleState;
import 'package:http/http.dart' as http;
import 'package:sqflite/sqflite.dart';

import '../app/auth_state.dart';
import '../core/net/connectivity_service.dart';
import 'api_service.dart';
import 'database_service.dart';
import 'sse_manager.dart';

enum OpResult { done, retry, later, drop }

class PendingOp {
  const PendingOp({
    required this.id,
    required this.kind,
    required this.key,
    required this.payload,
    required this.attempts,
    required this.rev,
    required this.createdAt,
  });

  final int id;
  final String kind;
  final String key;
  final Map<String, dynamic> payload;
  final int attempts;

  /// Bumped each time the row is re-enqueued, so a finished attempt never deletes newer work.
  final int rev;
  final int createdAt;
}

typedef OpRun = Future<OpResult> Function(PendingOp op);
typedef OpDropped = Future<void> Function(PendingOp op, String reason);

class _Handler {
  const _Handler(this.run, this.onDropped, this.maxAttempts);
  final OpRun run;
  final OpDropped? onDropped;
  final int maxAttempts;
}

/// How a failed attempt should be treated.
OpResult classifyFailure(Object e) {
  if (e is ApiException) {
    final s = e.statusCode;
    if (s < 400 || s == 401 || s == 408 || s == 425 || s == 429 || s >= 500) return OpResult.retry;
    return OpResult.drop; // 400/403/404/409/422 ...: the server said no
  }
  if (e is SocketException || e is TimeoutException || e is http.ClientException || e is HandshakeException) {
    return OpResult.later;
  }
  return OpResult.retry;
}

class PendingOps {
  PendingOps._();

  static final instance = PendingOps._();

  final _handlers = <String, _Handler>{};
  final _subs = <StreamSubscription<Object?>>[];
  Timer? _timer;
  Future<void>? _flushing;
  bool _again = false;
  bool _started = false;

  void register(String kind, OpRun run, {OpDropped? onDropped, int maxAttempts = 12}) {
    _handlers[kind] = _Handler(run, onDropped, maxAttempts);
  }

  /// Registers the built-in handlers and starts listening for "a way out opened".
  /// Safe to call many times; [enqueue] calls it too.
  void start() {
    if (_started) return;
    _started = true;
    _registerCore();
    _subs
      ..add(ConnectivityService.instance.states.listen((_) => unawaited(retryNow())))
      ..add(SSEManager().resyncStream.listen((_) => unawaited(retryNow())));
    // The minute timer is for while the app is on screen. In the background, a way out opening (network back,
    // the live connection resyncing) still runs the queue; the timer does not wake the phone every minute for it.
    try {
      _life ??= AppLifecycleListener(onStateChange: _onLifecycle);
    } catch (_) {
      // no app binding yet (unit tests): the timer simply runs
    }
    _tick();
  }

  AppLifecycleListener? _life;

  void _tick() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => unawaited(flush()));
  }

  void _onLifecycle(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        if (_timer == null) {
          _tick();
          unawaited(flush()); // catch up on what came due while away
        }
      case AppLifecycleState.paused || AppLifecycleState.detached:
        _timer?.cancel();
        _timer = null;
      case AppLifecycleState.inactive || AppLifecycleState.hidden:
        break;
    }
  }

  void _registerCore() {
    // Itinerary: the handler reads the destinations as they are when it runs (latest wins).
    register('itinerary.sync', (op) async {
      final userId = op.payload['user_id'] as String?;
      if (userId == null) return OpResult.drop;
      final destinations = await DatabaseService().getDestinations(userId);
      if (destinations.isEmpty) return OpResult.done;
      await ApiService().bulkUpdateItinerary(destinations);
      return OpResult.done;
    });
    // Profile edits: payloads are merged, so the server gets every changed field once.
    register('profile.update', (op) async {
      await ApiService().updateMyProfileToNew(op.payload);
      return OpResult.done;
    });
  }

  // ------------------------------------------------------------------ queue

  Future<void> enqueue(
    String kind, {
    String key = '',
    Map<String, dynamic> payload = const {},
    bool merge = false,
  }) async {
    start();
    final db = await DatabaseService().database;
    await db.transaction((tx) async {
      final rows = await tx.query('pending_ops', where: 'kind = ? AND op_key = ?', whereArgs: [kind, key], limit: 1);
      if (rows.isEmpty) {
        await tx.insert('pending_ops', {
          'kind': kind,
          'op_key': key,
          'payload': jsonEncode(payload),
          'attempts': 0,
          'next_at': 0,
          'rev': 0,
          'created_at': _now(),
        });
      } else {
        final old = _decode(rows.first['payload']);
        await tx.rawUpdate(
          'UPDATE pending_ops SET payload = ?, attempts = 0, next_at = 0, rev = rev + 1 WHERE id = ?',
          [jsonEncode(merge ? {...old, ...payload} : payload), rows.first['id']],
        );
      }
    });
    unawaited(flush());
  }

  Future<void> cancel(String kind, String key) async {
    final db = await DatabaseService().database;
    await db.delete('pending_ops', where: 'kind = ? AND op_key = ?', whereArgs: [kind, key]);
  }

  Future<bool> has(String kind, String key) async {
    final db = await DatabaseService().database;
    final rows = await db.query('pending_ops',
        columns: ['id'], where: 'kind = ? AND op_key = ?', whereArgs: [kind, key], limit: 1);
    return rows.isNotEmpty;
  }

  /// The keys that have a pending operation of any of [kinds].
  Future<Set<String>> keysOf(Iterable<String> kinds) async {
    final list = kinds.toList();
    if (list.isEmpty) return <String>{};
    final db = await DatabaseService().database;
    final rows = await db.query('pending_ops',
        columns: ['op_key'], where: 'kind IN (${List.filled(list.length, '?').join(',')})', whereArgs: list);
    return {for (final r in rows) r['op_key']! as String};
  }

  Future<int> count() async {
    final db = await DatabaseService().database;
    return Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM pending_ops')) ?? 0;
  }

  /// Sign-out: nothing queued by this user may run for the next one.
  Future<void> clear() async {
    final db = await DatabaseService().database;
    await db.delete('pending_ops');
  }

  // ------------------------------------------------------------------ running

  /// A way out just opened: everything is due now.
  Future<void> retryNow() async {
    final db = await DatabaseService().database;
    await db.update('pending_ops', {'next_at': 0});
    await flush();
  }

  /// Runs what is due, one pass at a time. A call during a pass makes it run again.
  Future<void> flush() {
    final running = _flushing;
    if (running != null) {
      _again = true;
      return running;
    }
    return _flushing = _run().whenComplete(() => _flushing = null);
  }

  Future<void> _run() async {
    do {
      _again = false;
      if (AuthState.instance.status != AuthStatus.signedIn) return;
      final db = await DatabaseService().database;
      final rows = await db.query('pending_ops', where: 'next_at <= ?', whereArgs: [_now()], orderBy: 'id');
      for (final row in rows) {
        if (AuthState.instance.status != AuthStatus.signedIn) return;
        await _attempt(db, _op(row));
      }
    } while (_again);
  }

  Future<void> _attempt(Database db, PendingOp op) async {
    final handler = _handlers[op.kind];
    if (handler == null) return; // feature not started yet: stays queued
    OpResult result;
    var reason = '';
    try {
      result = await handler.run(op);
    } catch (e) {
      result = classifyFailure(e);
      reason = '$e';
      debugPrint('[ops] ${op.kind}/${op.key} -> ${result.name}: $e');
    }
    switch (result) {
      case OpResult.done:
        await _remove(db, op);
      case OpResult.drop:
        await _remove(db, op);
        await _dropped(handler, op, reason.isEmpty ? 'The server refused it.' : reason);
      case OpResult.later:
        await _schedule(db, op, op.attempts, const Duration(seconds: 30));
      case OpResult.retry:
        final attempts = op.attempts + 1;
        if (attempts >= handler.maxAttempts) {
          await _remove(db, op);
          await _dropped(handler, op, reason.isEmpty ? 'Could not reach the server.' : reason);
        } else {
          await _schedule(db, op, attempts, _backoff(attempts));
        }
    }
  }

  Future<void> _dropped(_Handler handler, PendingOp op, String reason) async {
    try {
      await handler.onDropped?.call(op, reason);
    } catch (e) {
      debugPrint('[ops] onDropped ${op.kind}: $e');
    }
  }

  // Only touches the row if nobody re-enqueued it while the attempt was running.
  Future<void> _remove(Database db, PendingOp op) =>
      db.delete('pending_ops', where: 'id = ? AND rev = ?', whereArgs: [op.id, op.rev]);

  Future<void> _schedule(Database db, PendingOp op, int attempts, Duration after) => db.update(
        'pending_ops',
        {'attempts': attempts, 'next_at': _now() + after.inMilliseconds},
        where: 'id = ? AND rev = ?',
        whereArgs: [op.id, op.rev],
      );

  static Duration _backoff(int attempts) {
    final shift = attempts - 1 > 10 ? 10 : attempts - 1;
    final seconds = 5 * (1 << shift);
    return Duration(seconds: seconds > 300 ? 300 : seconds);
  }

  static int _now() => DateTime.now().millisecondsSinceEpoch;

  PendingOp _op(Map<String, Object?> r) => PendingOp(
        id: r['id']! as int,
        kind: r['kind']! as String,
        key: r['op_key']! as String,
        payload: _decode(r['payload']),
        attempts: r['attempts']! as int,
        rev: (r['rev'] as num?)?.toInt() ?? 0,
        createdAt: (r['created_at'] as num?)?.toInt() ?? 0,
      );

  static Map<String, dynamic> _decode(Object? raw) {
    try {
      final v = jsonDecode('$raw');
      return v is Map ? v.cast<String, dynamic>() : <String, dynamic>{};
    } catch (_) {
      return <String, dynamic>{};
    }
  }
}