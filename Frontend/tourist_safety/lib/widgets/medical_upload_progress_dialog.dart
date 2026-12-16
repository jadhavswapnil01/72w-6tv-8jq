// lib/widgets/medical_upload_progress_dialog.dart
import 'dart:io';
import 'dart:convert';
import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;
import 'package:tourist_safety/utils/app_colors.dart';
import 'package:tourist_safety/services/api_service.dart';

class MedicalUploadProgressDialog extends StatefulWidget {
  final List<Map<String, dynamic>> documents;
  final String token;

  const MedicalUploadProgressDialog({
    Key? key,
    required this.documents,
    required this.token,
  }) : super(key: key);

  @override
  State<MedicalUploadProgressDialog> createState() => _MedicalUploadProgressDialogState();
}

class _MedicalUploadProgressDialogState extends State<MedicalUploadProgressDialog> {
  final ApiService _apiService = ApiService();
  
  List<DocumentUploadStatus> _uploadStatuses = [];
  int _currentIndex = 0;
  bool _isComplete = false;
  String? _error;

  /// Documents that did not upload. Returned to the caller when the dialog closes.
  List<Map<String, dynamic>> get _failedDocuments => [
        for (var i = 0; i < widget.documents.length; i++)
          if (_uploadStatuses[i].hasError) widget.documents[i],
      ];

  @override
  void initState() {
    super.initState();
    _initializeStatuses();
    _startUploads();
  }

  void _initializeStatuses() {
    _uploadStatuses = widget.documents.map((doc) {
      return DocumentUploadStatus(
        fileName: doc['file_name'] ?? 'Document',
        filePath: doc['file_path'],
        recordType: doc['record_type'],
        stage: 'Waiting',
        progress: 0.0,
        isComplete: false,
        hasError: false,
      );
    }).toList();
  }

  Future<void> _startUploads() async {
    for (int i = 0; i < widget.documents.length; i++) {
      setState(() => _currentIndex = i);
      
      try {
        await _uploadDocument(i);
      } catch (e) {
        setState(() {
          _uploadStatuses[i].hasError = true;
          debugPrint('[medical] upload failed: $e');
          _uploadStatuses[i].stage = 'Could not upload. Check your connection and try again.';
          _error = 'Some documents failed to upload';
        });
      }
      
      // Small delay between uploads
      await Future.delayed(const Duration(milliseconds: 500));
    }
    
    setState(() => _isComplete = true);
    
    // Auto-close after 2 seconds if all successful
    if (_error == null) {
      await Future.delayed(const Duration(seconds: 2));
      if (mounted) Navigator.of(context).pop(_failedDocuments);
    }
  }

  Future<void> _uploadDocument(int index) async {
    final doc = widget.documents[index];
    final file = File(doc['file_path']);
    
    if (!await file.exists()) {
      throw Exception('File not found');
    }

    setState(() {
      _uploadStatuses[index].stage = 'Uploading...';
      _uploadStatuses[index].progress = 0.1;
    });

    // Upload file
    final request = http.MultipartRequest(
      'POST',
      Uri.parse('${_apiService.baseUrl}/medical/upload'),
    );

    request.headers['Authorization'] = 'Bearer ${widget.token}';
    request.headers['ngrok-skip-browser-warning'] = 'true';
    request.files.add(await http.MultipartFile.fromPath('file', file.path));
    
    if (doc['record_type'] != null) {
      request.fields['record_type'] = doc['record_type'];
    }

    final streamedResponse = await request.send().timeout(const Duration(minutes: 3));
    final response = await http.Response.fromStream(streamedResponse).timeout(const Duration(minutes: 1));

    if (response.statusCode != 200) {
      throw Exception('Upload failed: ${response.body}');
    }

    final data = json.decode(response.body);
    final fileHash = data['file_hash'];

    if (fileHash == null) {
      throw Exception('No file hash returned');
    }

    setState(() {
      _uploadStatuses[index].stage = 'Upload complete';
      _uploadStatuses[index].progress = 0.3;
      _uploadStatuses[index].fileHash = fileHash;
    });

    // Poll for analysis progress
    await _pollAnalysisProgress(index, fileHash);
  }

  Future<void> _pollAnalysisProgress(int index, String fileHash) async {
    const maxAttempts = 60; // 60 seconds max
    int attempts = 0;

    while (attempts < maxAttempts && !_uploadStatuses[index].isComplete) {
      await Future.delayed(const Duration(seconds: 1));
      attempts++;

      try {
        final response = await http.get(
          Uri.parse('${_apiService.baseUrl}/medical/analysis-progress/$fileHash'),
          headers: {
            'Authorization': 'Bearer ${widget.token}',
            'Accept': 'application/json',
            'ngrok-skip-browser-warning': 'true',
          },
        ).timeout(const Duration(seconds: 15));

        if (response.statusCode == 200) {
          final data = json.decode(response.body);
          
          if (data['success'] == true) {
            final progress = data['progress'];
            final percentage = (progress['percentage'] ?? 0) / 100.0;
            final stage = progress['message'] ?? 'Processing...';
            final isComplete = progress['is_complete'] == true;

            setState(() {
              _uploadStatuses[index].stage = stage;
              _uploadStatuses[index].progress = 0.3 + (percentage * 0.7); // 30% for upload, 70% for analysis
              
              if (isComplete) {
                _uploadStatuses[index].isComplete = true;
                _uploadStatuses[index].stage = 'Analysis complete';
                _uploadStatuses[index].progress = 1.0;
              }
            });

            if (isComplete) break;
          }
        }
      } catch (e) {
        debugPrint('Progress poll error: $e');
      }
    }

    // Timeout check
    if (!_uploadStatuses[index].isComplete) {
      setState(() {
        _uploadStatuses[index].stage = 'Analysis taking longer...';
        _uploadStatuses[index].isComplete = true;
        _uploadStatuses[index].progress = 1.0;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 500, maxHeight: 600),
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    _isComplete && _error == null 
                      ? Icons.check_circle_outline 
                      : Icons.upload_file_outlined,
                    color: AppColors.primary,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _isComplete 
                          ? (_error == null ? 'Upload complete' : 'Upload finished')
                          : 'Uploading Medical Documents',
                        style:  TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _isComplete
                          ? (_error ?? 'All documents processed')
                          : 'Document ${_currentIndex + 1} of ${widget.documents.length}',
                        style:  TextStyle(
                          fontSize: 13,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (_isComplete && _error == null)
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(_failedDocuments),
                    icon: const Icon(Icons.close),
                  ),
              ],
            ),
            
            const SizedBox(height: 24),
            const Divider(),
            const SizedBox(height: 16),
            
            Expanded(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: _uploadStatuses.length,
                itemBuilder: (context, index) {
                  return _buildDocumentStatus(_uploadStatuses[index], index);
                },
              ),
            ),
            
            if (_error != null) ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.error.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.warning_amber, color: AppColors.error, size: 20),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        _error!,
                        style: const TextStyle(fontSize: 12, color: AppColors.error),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            
            if (_isComplete) ...[
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () => Navigator.of(context).pop(_failedDocuments),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  child: const Text('Continue'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildDocumentStatus(DocumentUploadStatus status, int index) {
    final isCurrent = index == _currentIndex;
    final isWaiting = index > _currentIndex;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: status.hasError
          ? AppColors.error.withValues(alpha: 0.05)
          : isCurrent
            ? AppColors.primary.withValues(alpha: 0.05)
            : AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: status.hasError
            ? AppColors.error
            : isCurrent
              ? AppColors.primary
              : AppColors.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: status.hasError
                    ? AppColors.error.withValues(alpha: 0.1)
                    : status.isComplete
                      ? AppColors.success.withValues(alpha: 0.1)
                      : AppColors.primary.withValues(alpha: 0.1),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  status.hasError
                    ? Icons.error_outline
                    : status.isComplete
                      ? Icons.check_circle_outline
                      : isWaiting
                        ? Icons.pending_outlined
                        : Icons.sync,
                  size: 16,
                  color: status.hasError
                    ? AppColors.error
                    : status.isComplete
                      ? AppColors.success
                      : AppColors.primary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      status.fileName,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      status.stage,
                      style: TextStyle(
                        fontSize: 11,
                        color: status.hasError 
                          ? AppColors.error 
                          : AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          
          if (!isWaiting && !status.isComplete) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: status.progress,
                backgroundColor: AppColors.border,
                valueColor: AlwaysStoppedAnimation<Color>(
                  status.hasError ? AppColors.error : AppColors.primary,
                ),
                minHeight: 4,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class DocumentUploadStatus {
  final String fileName;
  final String filePath;
  final String? recordType;
  String stage;
  double progress;
  bool isComplete;
  bool hasError;
  String? fileHash;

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
}