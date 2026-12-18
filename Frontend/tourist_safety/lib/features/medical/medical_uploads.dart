import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../app/routes.dart';
import '../../core/notifications/app_event.dart';
import '../../core/notifications/app_events.dart';
import '../../core/push/push_channels.dart';
import '../../services/api_service.dart';
import 'medical_records_store.dart';

/// One document of an upload: where it is, and the step it is at.
class DocumentUploadStatus {
  DocumentUploadStatus({
    required this.fileName,
    required this.filePath,
    this.recordType,
    this.stage = 'Waiting',
    this.progress = 0.0,
    this.isComplete = false,
    this.hasError = false,
    this.fileHash,
  });

  final String fileName;
  final String filePath;
  final String? recordType;
  String stage;
  double progress;
  bool isComplete;
  bool hasError;
  String? fileHash;
}

/// Medical documents being uploaded and read. The work lives here, not in the dialog that shows it,
/// so the traveller can close the dialog ("Continue later"): the upload and the reading go on, the
/// medical records screen shows where they are, and a notification says when they are done.
class MedicalUploads extends ChangeNotifier {
  MedicalUploads._();

  static final instance = MedicalUploads._();

  final ApiService _api = ApiService();

  List<DocumentUploadStatus> _docs = const [];
  int _current = 0;
  bool _done = true;
  String? _error;
  Future<List<Map<String, dynamic>>>? _running;
  List<Map<String, dynamic>> _sources = const [];

  /// Screens showing the batch; when none is when it finishes, the traveller gets a notification.
  int watchers = 0;

  List<DocumentUploadStatus> get documents => _docs;
  int get current => _current;
  bool get running => !_done;
  bool get done => _done;
  String? get error => _error;

  /// Starts uploading [documents] (each `file_name`, `file_path`, `record_type`), or joins the batch
  /// already running. Completes with the documents that did not upload.
  Future<List<Map<String, dynamic>>> start(List<Map<String, dynamic>> documents, String token) {
    final busy = _running;
    if (busy != null && !_done) return busy;
    _sources = documents;
    _docs = [
      for (final d in documents)
        DocumentUploadStatus(
          fileName: '${d['file_name'] ?? 'Document'}',
          filePath: '${d['file_path']}',
          recordType: d['record_type'] as String?,
        ),
    ];
    _current = 0;
    _done = false;
    _error = null;
    notifyListeners();
    return _running = _run(token);
  }

  List<Map<String, dynamic>> get _failed => [
    for (var i = 0; i < _docs.length; i++)
      if (_docs[i].hasError) _sources[i],
  ];

  Future<List<Map<String, dynamic>>> _run(String token) async {
    for (var i = 0; i < _docs.length; i++) {
      _current = i;
      notifyListeners();
      try {
        await _upload(i, token);
      } catch (e) {
        debugPrint('[medical] upload failed: $e');
        _docs[i]
          ..hasError = true
          ..stage = 'Could not upload. Check your connection and try again.';
        _error = 'Some documents failed to upload';
        notifyListeners();
      }
    }
    _done = true;
    notifyListeners();
    unawaited(MedicalRecordsStore.instance.refresh(quiet: true));
    if (watchers == 0) unawaited(_tell());
    return _failed;
  }

  /// The traveller left the dialog: say how it went, with a tap to the records.
  Future<void> _tell() {
    final ok = _docs.where((d) => !d.hasError).length;
    final bad = _docs.length - ok;
    final title = bad == 0
        ? (ok == 1 ? 'Medical record read' : '$ok medical records read')
        : (ok == 0 ? 'Could not upload your document' : '$ok read, $bad could not upload');
    return AppEvents.instance.emit(
      AppEvent(
        id: 'medical-upload',
        kind: AppEventKind.system,
        title: title,
        body: bad == 0 ? 'Tap to see what Saarthi found.' : 'Tap to open your records and try again.',
        channelId: PushChannels.assistant,
        route: Routes.medical,
        severity: bad == 0 ? AppEventSeverity.success : AppEventSeverity.warning,
      ),
    );
  }

  Future<void> _upload(int index, String token) async {
    final doc = _docs[index];
    final file = File(doc.filePath);
    if (!await file.exists()) throw Exception('File not found');
    doc
      ..stage = 'Uploading...'
      ..progress = 0.1;
    notifyListeners();

    final request = http.MultipartRequest('POST', Uri.parse('${_api.baseUrl}/medical/upload'))
      ..headers['Authorization'] = 'Bearer $token'
      ..headers['ngrok-skip-browser-warning'] = 'true'
      ..files.add(await http.MultipartFile.fromPath('file', file.path));
    if (doc.recordType != null) request.fields['record_type'] = doc.recordType!;

    // The server reads the document before it answers, so the answer can take a while.
    doc
      ..stage = 'Reading the document...'
      ..progress = 0.3;
    notifyListeners();
    final streamed = await request.send().timeout(const Duration(minutes: 3));
    final response = await http.Response.fromStream(streamed).timeout(const Duration(minutes: 1));
    if (response.statusCode != 200) throw Exception('Upload failed: ${response.statusCode}');
    final hash = (json.decode(response.body) as Map)['file_hash'];
    if (hash == null) throw Exception('No file hash returned');
    doc
      ..fileHash = '$hash'
      ..stage = 'Upload complete'
      ..progress = 0.8;
    notifyListeners();
    await _follow(index, '$hash', token);
  }

  /// The reading's last steps, from the server's progress record.
  Future<void> _follow(int index, String hash, String token) async {
    final doc = _docs[index];
    for (var attempt = 0; attempt < 60 && !doc.isComplete; attempt++) {
      try {
        final response = await http
            .get(
              Uri.parse('${_api.baseUrl}/medical/analysis-progress/$hash'),
              headers: {
                'Authorization': 'Bearer $token',
                'Accept': 'application/json',
                'ngrok-skip-browser-warning': 'true',
              },
            )
            .timeout(const Duration(seconds: 15));
        if (response.statusCode == 200) {
          final data = json.decode(response.body) as Map;
          if (data['success'] == true) {
            final p = (data['progress'] as Map).cast<String, Object?>();
            final pct = ((p['percentage'] as num?) ?? 0) / 100.0;
            if (p['is_complete'] == true) {
              doc
                ..isComplete = true
                ..stage = 'Analysis complete'
                ..progress = 1.0;
            } else {
              doc
                ..stage = '${p['message'] ?? 'Processing...'}'
                ..progress = 0.8 + pct * 0.2;
            }
            notifyListeners();
            if (doc.isComplete) return;
          }
        }
      } catch (e) {
        debugPrint('[medical] progress: $e');
      }
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    if (!doc.isComplete) {
      doc
        ..stage = 'Still reading. It shows in your records when done.'
        ..isComplete = true
        ..progress = 1.0;
      notifyListeners();
    }
  }
}
