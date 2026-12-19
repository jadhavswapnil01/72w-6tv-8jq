import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/features/medical/medical_uploads.dart';
import 'package:tourist_safety/utils/app_colors.dart';

export 'package:tourist_safety/features/medical/medical_uploads.dart' show DocumentUploadStatus;

/// Shows [MedicalUploads] at work. Pops with the documents that did not upload, or with null when the
/// traveller chose "Continue later" ([canLeave]): the upload goes on and a notification follows.
class MedicalUploadProgressDialog extends StatefulWidget {
  const MedicalUploadProgressDialog({
    super.key,
    required this.documents,
    required this.token,
    this.canLeave = false,
  });

  final List<Map<String, dynamic>> documents;
  final String token;
  final bool canLeave;

  @override
  State<MedicalUploadProgressDialog> createState() => _MedicalUploadProgressDialogState();
}

class _MedicalUploadProgressDialogState extends State<MedicalUploadProgressDialog> {
  final _u = MedicalUploads.instance;
  List<Map<String, dynamic>> _failed = const [];

  List<DocumentUploadStatus> get _uploadStatuses => _u.documents;
  int get _currentIndex => _u.current;
  bool get _isComplete => _u.done;
  String? get _error => _u.error;

  @override
  void initState() {
    super.initState();
    _u.watchers++;
    _u.addListener(_changed);
    unawaited(_go());
  }

  @override
  void dispose() {
    _u.removeListener(_changed);
    _u.watchers--;
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _go() async {
    _failed = await _u.start(widget.documents, widget.token);
    if (!mounted) return;
    // Closes by itself a moment after everything went through.
    if (_failed.isEmpty) {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (mounted) Navigator.of(context).pop(_failed);
    }
  }

  List<Map<String, dynamic>> get _failedDocuments => _failed;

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
                          : 'Reading your documents',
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
            
            if (!_isComplete && widget.canLeave) ...[
              const SizedBox(height: 16),
              Text(
                'You can continue using Saarthi. Reading goes on, and a notification tells you when it is done.',
                style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Continue later'),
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
