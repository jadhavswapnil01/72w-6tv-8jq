// lib/features/medical/medical_records_store.dart  (NEW)
//
// One source of truth for the medical-records list, shared by Home's card and the Medical screen.
//  * Shows the last saved list instantly (kept in the app_settings table, per user).
//  * Fetches from the server only when asked (ensureFresh / refresh), one request at a time.
//  * Keeps "empty" and "could not ask" apart: [MedicalRecordsState.failure] is set on error and the
//    saved list stays on screen.
//  * Retries by itself when the connection / server comes back.
//  * Forgets everything when the user signs out.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:tourist_safety/app/auth_state.dart';
import 'package:tourist_safety/core/net/connectivity_service.dart';
import 'package:tourist_safety/services/database_service.dart';
import 'package:tourist_safety/services/medical_service.dart';

@immutable
class MedicalRecordsState {
  const MedicalRecordsState({
    this.records,
    this.loading = false,
    this.failure,
    this.syncedAt,
    this.fromCache = false,
  });

  /// Null until something is known (saved copy or server answer).
  final List<Map<String, dynamic>>? records;

  /// A request is running.
  final bool loading;

  /// The last request failed. [records], if any, are the saved copy.
  final MedicalFailure? failure;

  /// When [records] were last confirmed by the server.
  final DateTime? syncedAt;

  /// [records] come from the phone's saved copy; the server has not confirmed them this session.
  final bool fromCache;

  MedicalRecordsState copyWith({
    List<Map<String, dynamic>>? records,
    bool? loading,
    MedicalFailure? failure,
    bool clearFailure = false,
    DateTime? syncedAt,
    bool? fromCache,
  }) =>
      MedicalRecordsState(
        records: records ?? this.records,
        loading: loading ?? this.loading,
        failure: clearFailure ? null : (failure ?? this.failure),
        syncedAt: syncedAt ?? this.syncedAt,
        fromCache: fromCache ?? this.fromCache,
      );
}

class MedicalRecordsStore extends ValueNotifier<MedicalRecordsState> {
  MedicalRecordsStore({
    Future<List<Map<String, dynamic>>> Function()? fetch,
    DatabaseService? db,
    bool watchSession = true,
  })  : _fetch = fetch ?? MedicalService().fetchMyMedicalRecords,
        _db = db ?? DatabaseService(),
        super(const MedicalRecordsState()) {
    if (watchSession) _watchSession();
  }

  static final MedicalRecordsStore instance = MedicalRecordsStore();

  static const _cacheKey = 'medical_records_cache_v1';

  final Future<List<Map<String, dynamic>>> Function() _fetch;
  final DatabaseService _db;

  Future<void>? _inflight;
  bool _cacheLoaded = false;
  bool _requested = false;
  DateTime? _confirmedAt;
  int _epoch = 0; // bumped on sign-out so late answers of the old session are dropped

  void _watchSession() {
    AuthState.instance.addListener(() {
      if (AuthState.instance.status != AuthStatus.signedIn) _reset();
    });
    ConnectivityService.instance.states.listen((net) {
      final failure = value.failure;
      if (_requested && !net.offline && failure != null && failure.kind != MedicalFailureKind.unauthorized) {
        unawaited(refresh(quiet: true));
      }
    });
  }

  void _reset() {
    _epoch++;
    _cacheLoaded = false;
    _requested = false;
    _confirmedAt = null;
    _inflight = null;
    value = const MedicalRecordsState();
    unawaited(_db.saveSetting(_cacheKey, '').catchError((Object e) => debugPrint('[medical] cache wipe: $e')));
  }

  /// Shows the saved list (a local read). Safe to call often; reads once.
  Future<void> loadCache() async {
    if (_cacheLoaded) return;
    _cacheLoaded = true;
    final epoch = _epoch;
    try {
      final cached = await _readCache();
      if (cached == null || epoch != _epoch || value.records != null) return;
      value = value.copyWith(records: cached.$1, syncedAt: cached.$2, fromCache: true);
    } catch (e) {
      debugPrint('[medical] cache read: $e');
    }
  }

  /// Saved list now; asks the server too unless it answered less than [maxAge] ago.
  Future<void> ensureFresh({Duration maxAge = const Duration(minutes: 2)}) async {
    await loadCache();
    final at = _confirmedAt;
    if (at != null && value.failure == null && DateTime.now().difference(at) < maxAge) return;
    await refresh();
  }

  /// Asks the server now (one request at a time). [quiet] leaves the loading flag alone, for polling.
  Future<void> refresh({bool quiet = false}) {
    _requested = true;
    return _inflight ??= _run(quiet).whenComplete(() => _inflight = null);
  }

  /// The list changed on the server (upload, delete): the next [ensureFresh] asks again.
  void invalidate() => _confirmedAt = null;

  /// Drops a record from the list at once (after a delete) and from the saved copy.
  void removeLocally(String fileHash) {
    final list = value.records;
    if (list == null) return;
    final next = [for (final r in list) if (r['file_hash'] != fileHash) r];
    value = value.copyWith(records: next);
    unawaited(_writeCache(next, value.syncedAt ?? DateTime.now()));
  }

  Future<void> _run(bool quiet) async {
    final epoch = _epoch;
    await loadCache();
    if (epoch != _epoch) return;
    if (!quiet) value = value.copyWith(loading: true);
    try {
      // No link at all: say so at once instead of waiting for a timeout.
      if (!ConnectivityService.instance.current.online) throw const MedicalFailure.offline();
      final records = await _fetch();
      if (epoch != _epoch) return;
      final now = DateTime.now();
      _confirmedAt = now;
      value = MedicalRecordsState(records: records, syncedAt: now);
      unawaited(_writeCache(records, now));
    } on MedicalFailure catch (f) {
      if (epoch != _epoch) return;
      value = value.copyWith(loading: false, failure: f);
    } catch (e) {
      debugPrint('[medical] refresh: $e');
      if (epoch != _epoch) return;
      value = value.copyWith(loading: false, failure: const MedicalFailure.server());
    }
  }

  Future<(List<Map<String, dynamic>>, DateTime)?> _readCache() async {
    final raw = await _db.getSetting(_cacheKey);
    if (raw == null || raw.isEmpty) return null;
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return null;
    final owner = (await _db.getUserProfile())?.id;
    if (owner == null || decoded['owner'] != owner) return null; // another user's copy
    final list = decoded['records'];
    final at = DateTime.tryParse('${decoded['saved_at']}');
    if (list is! List || at == null) return null;
    return ([for (final r in list) if (r is Map) Map<String, dynamic>.from(r)], at);
  }

  Future<void> _writeCache(List<Map<String, dynamic>> records, DateTime at) async {
    try {
      final owner = (await _db.getUserProfile())?.id;
      if (owner == null) return;
      await _db.saveSetting(
        _cacheKey,
        jsonEncode({'owner': owner, 'saved_at': at.toIso8601String(), 'records': records}),
      );
    } catch (e) {
      debugPrint('[medical] cache write: $e');
    }
  }
}
