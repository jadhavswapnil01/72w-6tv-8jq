// lib/services/medical_service.dart  (FULL REPLACEMENT)
//
// What changed:
//  * Every call has a timeout (no more requests that hang forever).
//  * Every failure is a [MedicalFailure] with a kind (offline / timeout / unauthorized / server)
//    and a message that is safe to show to the user. Its toString() is that message, so the
//    existing `'Failed: $e'` snackbars now read well.
//  * [fetchMyMedicalRecords] THROWS instead of returning [] on error, so callers can tell
//    "no documents" from "could not ask". [getMyMedicalRecords] is kept (old behaviour) so any
//    caller outside this dump still compiles.
//  * A 401 signs the user out the same way ApiService does.
//  * Sends the ngrok header like the rest of the app.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:tourist_safety/app/auth_state.dart';
import 'package:tourist_safety/services/api_service.dart';
import 'package:tourist_safety/services/database_service.dart';

enum MedicalFailureKind { offline, timeout, unauthorized, server }

/// Why a medical request did not work, in words a traveller can act on.
class MedicalFailure implements Exception {
  const MedicalFailure(this.kind, this.message, {this.statusCode});

  const MedicalFailure.offline()
      : this(MedicalFailureKind.offline, 'No connection. Connect to the internet and try again.');
  const MedicalFailure.timeout()
      : this(MedicalFailureKind.timeout, 'The server took too long to answer. Try again.');
  const MedicalFailure.unauthorized()
      : this(MedicalFailureKind.unauthorized, 'Sign in again to see your medical records.', statusCode: 401);
  const MedicalFailure.server([String message = "Couldn't reach your records right now. Try again."])
      : this(MedicalFailureKind.server, message);

  final MedicalFailureKind kind;
  final String message;
  final int? statusCode;

  /// The phone, not the request, is the likely problem.
  bool get isNetwork => kind == MedicalFailureKind.offline || kind == MedicalFailureKind.timeout;

  @override
  String toString() => message;
}

class MedicalService {
  static final MedicalService _instance = MedicalService._internal();
  factory MedicalService() => _instance;
  MedicalService._internal();

  static const _readTimeout = Duration(seconds: 20);
  static const _writeTimeout = Duration(seconds: 60);
  static const _uploadTimeout = Duration(minutes: 3);

  final ApiService _apiService = ApiService();
  final DatabaseService _dbService = DatabaseService();

  Uri _uri(String path) => Uri.parse('${_apiService.baseUrl}$path');

  Map<String, String> _headers(String token, {bool json = false}) => {
        'Authorization': 'Bearer $token',
        'Accept': 'application/json',
        'ngrok-skip-browser-warning': 'true',
        if (json) 'Content-Type': 'application/json',
      };

  Future<String> _token() async {
    final token = await _dbService.getValidAuthToken();
    if (token == null || token.isEmpty) throw const MedicalFailure.unauthorized();
    return token;
  }

  /// Runs [request] with the auth token, a timeout, and network errors turned into [MedicalFailure].
  Future<http.Response> _send(
    Future<http.Response> Function(String token) request, {
    Duration timeout = _readTimeout,
  }) async {
    final token = await _token();
    try {
      final res = await request(token).timeout(timeout);
      if (res.statusCode == 401) {
        AuthState.instance.sessionExpired();
        throw const MedicalFailure.unauthorized();
      }
      return res;
    } on MedicalFailure {
      rethrow;
    } on TimeoutException {
      throw const MedicalFailure.timeout();
    } on http.ClientException catch (e) {
      debugPrint('[medical] network: $e');
      throw const MedicalFailure.offline();
    } on IOException catch (e) {
      debugPrint('[medical] network: $e');
      throw const MedicalFailure.offline();
    }
  }

  /// The server's own explanation for a 4xx (e.g. "File type not supported"); a plain message for 5xx.
  MedicalFailure _failure(http.Response res, String fallback) {
    var message = fallback;
    if (res.statusCode < 500) {
      try {
        final d = json.decode(res.body);
        final detail = d is Map ? d['detail'] : null;
        if (detail is String && detail.isNotEmpty) message = detail;
      } catch (_) {}
    }
    return MedicalFailure(MedicalFailureKind.server, message, statusCode: res.statusCode);
  }

  Map<String, dynamic> _map(http.Response res) {
    try {
      final d = json.decode(res.body);
      if (d is Map) return Map<String, dynamic>.from(d);
    } catch (_) {}
    throw const MedicalFailure.server('The server sent an unexpected answer. Try again.');
  }

  /// Upload medical document (the progress dialog in the UI uses its own copy of this call).
  Future<Map<String, dynamic>> uploadMedicalDocument({
    required File file,
    String? recordType,
    Function(String status)? onProgress,
  }) async {
    onProgress?.call('Uploading document...');
    final res = await _send((token) async {
      final request = http.MultipartRequest('POST', _uri('/medical/upload'))
        ..headers.addAll(_headers(token))
        ..files.add(await http.MultipartFile.fromPath('file', file.path));
      if (recordType != null) request.fields['record_type'] = recordType;
      onProgress?.call('Analyzing with AI...');
      return http.Response.fromStream(await request.send());
    }, timeout: _uploadTimeout);
    if (res.statusCode != 200) throw _failure(res, 'Upload failed. Try again.');
    onProgress?.call('Analysis complete!');
    return _map(res);
  }

  /// All medical records with their analysis status. Throws [MedicalFailure] when it cannot answer.
  Future<List<Map<String, dynamic>>> fetchMyMedicalRecords() async {
    final res = await _send((t) => http.get(_uri('/medical/my-records'), headers: _headers(t)));
    if (res.statusCode != 200) throw _failure(res, "Couldn't load your records. Try again.");
    final data = _map(res);
    if (data['success'] != true) throw const MedicalFailure.server();
    final records = data['records'];
    if (records == null) return [];
    if (records is! List) throw const MedicalFailure.server('The server sent an unexpected answer. Try again.');
    return [for (final r in records) if (r is Map) Map<String, dynamic>.from(r)];
  }

  /// Old behaviour, kept so other callers still compile: any failure reads as "no records".
  /// Prefer [fetchMyMedicalRecords] or MedicalRecordsStore.
  @Deprecated('Swallows errors; use fetchMyMedicalRecords or MedicalRecordsStore')
  Future<List<Map<String, dynamic>>> getMyMedicalRecords() async {
    try {
      return await fetchMyMedicalRecords();
    } catch (e) {
      debugPrint('[medical] fetch records: $e');
      return [];
    }
  }

  /// Patient-friendly analysis for a record.
  Future<Map<String, dynamic>> getRecordAnalysis(String fileHash) async {
    final res = await _send(
      (t) => http.get(_uri('/medical/records/${Uri.encodeComponent(fileHash)}/analysis'), headers: _headers(t)),
    );
    if (res.statusCode != 200) throw _failure(res, "Couldn't load the analysis. Try again.");
    return _map(res);
  }

  /// Analyse an existing record again (old records without analysis).
  Future<Map<String, dynamic>> reanalyzeRecord(
    String fileHash, {
    Function(String status)? onProgress,
  }) async {
    onProgress?.call('Starting analysis...');
    final res = await _send(
      (t) => http.post(_uri('/medical/records/${Uri.encodeComponent(fileHash)}/reanalyze'), headers: _headers(t)),
      timeout: _writeTimeout,
    );
    if (res.statusCode != 200) throw _failure(res, 'Analysis failed. Try again.');
    onProgress?.call('Analysis complete!');
    return _map(res);
  }

  /// Download own medical file.
  Future<List<int>> downloadMyMedicalFile(String fileHash) async {
    final res = await _send(
      (t) => http.get(
        _uri('/medical/download/${Uri.encodeComponent(fileHash)}'),
        headers: {..._headers(t), 'Accept': 'application/octet-stream'},
      ),
      timeout: _writeTimeout,
    );
    if (res.statusCode != 200) throw _failure(res, 'Download failed. Try again.');
    return res.bodyBytes;
  }

  /// Delete medical record.
  Future<bool> deleteMedicalRecord(String fileHash) async {
    final res = await _send(
      (t) => http.delete(_uri('/medical/records/${Uri.encodeComponent(fileHash)}'), headers: _headers(t)),
      timeout: _writeTimeout,
    );
    if (res.statusCode != 200) throw _failure(res, 'Delete failed. Try again.');
    return true;
  }

  /// Poll analysis progress (the upload dialog polls on its own; kept for other callers).
  Stream<Map<String, dynamic>> pollAnalysisProgress(String fileHash) async* {
    for (var attempt = 0; attempt < 60; attempt++) {
      await Future.delayed(const Duration(seconds: 1));
      try {
        final res = await _send(
          (t) => http.get(
            _uri('/medical/analysis-progress/${Uri.encodeComponent(fileHash)}'),
            headers: _headers(t),
          ),
        );
        if (res.statusCode != 200) continue;
        final data = _map(res);
        if (data['success'] != true || data['progress'] is! Map) continue;
        final progress = Map<String, dynamic>.from(data['progress'] as Map);
        yield progress;
        if (progress['is_complete'] == true) return;
      } on MedicalFailure catch (f) {
        debugPrint('[medical] progress poll: $f');
        if (f.kind == MedicalFailureKind.unauthorized) return;
      }
    }
  }

  /// Create sharing bundle.
  Future<Map<String, dynamic>> createSharingBundle({
    required String bundleName,
    required List<String> recordHashes,
    int expiresHours = 24,
  }) async {
    final res = await _send(
      (t) => http.post(
        _uri('/medical/create-share-bundle'),
        headers: _headers(t, json: true),
        body: json.encode({
          'bundle_name': bundleName,
          'record_hashes': recordHashes,
          'expires_hours': expiresHours,
        }),
      ),
      timeout: _writeTimeout,
    );
    if (res.statusCode != 200) throw _failure(res, "Couldn't create the share link. Try again.");
    return _map(res);
  }
}
