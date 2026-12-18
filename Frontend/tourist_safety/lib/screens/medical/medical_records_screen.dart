// lib/screens/medical/medical_records_screen.dart  (FULL REPLACEMENT)
//
// What changed:
//  * Reads MedicalRecordsStore: opens instantly with the saved list, refreshes in the background
//    (no full skeleton on every open), and shows an explicit offline/failed state.
//  * Upload uses the shared flow (same file types and progress dialog as Home).
//  * The duplicate _ShareMedicalRecordsSheet (hard-coded Colors.white) and the dead AnalysisDialog
//    are gone; the shared sheet is used.
//  * While a record is "processing" the list re-checks every 5 s (up to 2 minutes).
//  * Errors read as sentences, not exception text; downloaded file names are sanitised.
import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/features/medical/medical_documents.dart';
import 'package:tourist_safety/features/medical/medical_records_store.dart';
import 'package:tourist_safety/features/medical/share_medical_records_sheet.dart';
import 'package:tourist_safety/services/medical_service.dart';
import 'package:tourist_safety/utils/app_colors.dart';
import 'package:tourist_safety/widgets/app_feedback.dart';
import 'package:tourist_safety/widgets/enhanced_analysis_dialog.dart';
import 'package:tourist_safety/widgets/loading_skeleton.dart';
import 'package:tourist_safety/widgets/app_page.dart';

class MedicalRecordsScreen extends StatefulWidget {
  const MedicalRecordsScreen({super.key});

  @override
  State<MedicalRecordsScreen> createState() => _MedicalRecordsScreenState();
}

class _MedicalRecordsScreenState extends State<MedicalRecordsScreen> {
  /// Clears the floating top bar; set by AppPage each build (spec §5.17).
  EdgeInsets _inset = EdgeInsets.zero;

  static const _maxPollRounds = 24;

  final MedicalRecordsStore _store = MedicalRecordsStore.instance;
  bool _uploading = false;
  Timer? _analysisPoll;
  int _pollRounds = 0;

  @override
  void initState() {
    super.initState();
    _store.addListener(_syncAnalysisPoll);
    // Saved list shows at once; the server is asked unless it answered in the last 30 s.
    unawaited(_store.ensureFresh(maxAge: const Duration(seconds: 30)));
  }

  @override
  void dispose() {
    _store.removeListener(_syncAnalysisPoll);
    _analysisPoll?.cancel();
    super.dispose();
  }

  void _syncAnalysisPoll() {
    final processing = (_store.value.records ?? const []).any(
      (r) => r['analysis_status'] == 'processing',
    );
    if (!processing) {
      _analysisPoll?.cancel();
      _analysisPoll = null;
      _pollRounds = 0;
      return;
    }
    if (_analysisPoll != null || _pollRounds >= _maxPollRounds) return;
    _analysisPoll = Timer.periodic(const Duration(seconds: 5), (timer) {
      if (++_pollRounds >= _maxPollRounds) {
        timer.cancel();
        _analysisPoll = null;
        return;
      }
      unawaited(_store.refresh(quiet: true));
    });
  }

  String _friendly(Object e) {
    debugPrint('[medical] $e');
    return e is MedicalFailure ? e.message : 'Something went wrong. Try again.';
  }

  void _showSnackBar(String message, {required bool isError}) =>
      AppFeedback.show(
        context,
        message,
        kind: isError ? FeedbackKind.error : FeedbackKind.success,
      );

  Future<void> _uploadDocument() async {
    if (_uploading) return;
    setState(() => _uploading = true);
    try {
      final uploaded = await uploadMedicalDocumentFlow(context);
      if (uploaded)
        _showSnackBar('Document uploaded and analyzed', isError: false);
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppPage(
      title: 'Medical records',
      actions: [
        IconButton(
          icon: const Icon(Icons.add_photo_alternate_outlined),
          onPressed: _uploading ? null : _uploadDocument,
          tooltip: 'Upload document',
        ),
      ],
      bodyBuilder: (context, inset) {
        _inset = inset;
        return Stack(
          children: [
            Positioned.fill(
              child: ValueListenableBuilder<MedicalRecordsState>(
                valueListenable: _store,
                builder: (context, state, _) => _buildBody(state),
              ),
            ),
            // A document still being read after its dialog was closed: where it is, a tap to watch.
            Positioned(
              left: 16,
              right: 16,
              bottom: inset.bottom + 16,
              child: const MedicalUploadBanner(),
            ),
          ],
        );
      },
    );
  }

  Widget _buildBody(MedicalRecordsState state) {
    final records = state.records;
    final failure = state.failure;
    if (records == null)
      return failure == null ? _buildSkeleton() : _buildFailureState(failure);
    if (records.isEmpty) {
      if (failure != null)
        return _buildFailureState(
          failure,
        ); // cannot tell "empty" from "could not ask"
      if (state.fromCache)
        return _buildSkeleton(); // saved copy was empty: wait for the server
      return _buildEmptyState();
    }
    return _buildRecordsList(state);
  }

  Widget _buildSkeleton() {
    return LoadingSkeleton(
      child: ListView(
        padding: _inset,
        physics: const NeverScrollableScrollPhysics(),
        children: [
          for (final name in const [
            'Prescription from the clinic.pdf',
            'Blood test report.pdf',
            'Vaccination card.jpg',
          ])
            _buildRecordCard({
              'filename': name,
              'record_type': 'prescription',
              'has_analysis': true,
              'analysis_status': 'completed',
              'file_hash': '',
            }),
        ],
      ),
    );
  }

  Widget _buildFailureState(MedicalFailure failure) {
    final offline = failure.kind == MedicalFailureKind.offline;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              offline ? Icons.cloud_off_outlined : Icons.error_outline,
              size: 64,
              color: Colors.grey.shade400,
            ),
            const SizedBox(height: 20),
            Text(
              offline ? "You're offline" : "Couldn't load your records",
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              failure.message,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 24),
            FilledButton.tonalIcon(
              onPressed: () => _store.refresh(),
              icon: const Icon(Icons.refresh),
              label: const Text('Try again'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.medical_information_outlined,
              size: 80,
              color: Colors.grey.shade300,
            ),
            const SizedBox(height: 24),
            Text(
              'No medical records yet',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Upload your medical documents for AI-powered insights',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, color: Colors.grey.shade600),
            ),
            const SizedBox(height: 32),
            ElevatedButton.icon(
              onPressed: _uploading ? null : _uploadDocument,
              icon: const Icon(Icons.upload_file),
              label: const Text('Upload your first document'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 12,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRecordsList(MedicalRecordsState state) {
    final records = state.records!;
    return Stack(
      children: [
        RefreshIndicator(
          onRefresh: _store.refresh,
          edgeOffset: _inset.top,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: _inset,
            children: [
              if (state.failure != null) _buildStaleBanner(state),
              _buildAiInfoCard(),
              const SizedBox(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '${records.length} Document${records.length != 1 ? 's' : ''}',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: state.failure?.kind == MedicalFailureKind.offline
                        ? null
                        : () => showShareMedicalRecordsSheet(context, records),
                    icon: const Icon(Icons.share_outlined, size: 18),
                    label: const Text('Share'),
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.primary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              for (final record in records) _buildRecordCard(record),
            ],
          ),
        ),
        if (state.loading)
          const Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: LinearProgressIndicator(minHeight: 2),
          ),
      ],
    );
  }

  Widget _buildStaleBanner(MedicalRecordsState state) {
    final failure = state.failure!;
    final why = failure.kind == MedicalFailureKind.offline
        ? "You're offline"
        : "Couldn't refresh";
    final when = state.syncedAt == null
        ? 'the saved list'
        : 'the list saved ${medicalAgoLabel(state.syncedAt!)}';
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(
        color: AppColors.warningSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.warningBorder),
      ),
      child: Row(
        children: [
          Icon(
            Icons.cloud_off_outlined,
            size: 18,
            color: AppColors.warningContent,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '$why. Showing $when.',
              style: TextStyle(fontSize: 12, color: AppColors.textPrimary),
            ),
          ),
          TextButton(
            onPressed: state.loading ? null : () => _store.refresh(),
            child: const Text('Retry'),
          ),
        ],
      ),
    );
  }

  Widget _buildAiInfoCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.aiCardBackground,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.aiCardBorder),
        boxShadow: [
          BoxShadow(
            color: AppColors.shadowLight,
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.purple.withValues(alpha: 0.2),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.psychology, color: Colors.purple, size: 24),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Analysis',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Every document is analyzed for your safety',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRecordCard(Map<String, dynamic> record) {
    final hasAnalysis = record['has_analysis'] == true;
    final analysisStatus = record['analysis_status'] ?? 'unknown';

    return Card(
      elevation: 0,
      color: AppColors.cardSurface,
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: AppColors.border),
      ),
      child: InkWell(
        onTap: hasAnalysis ? () => _openAnalysis(record) : null,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.info.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      Icons.description_outlined,
                      color: AppColors.info,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          record['filename'] ?? 'Document',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                            color: AppColors.textPrimary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          medicalKindLabel(record['record_type']),
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (hasAnalysis)
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppColors.success.withValues(alpha: 0.15),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.verified,
                        color: AppColors.success,
                        size: 20,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              if (analysisStatus == 'completed')
                _statusChip(
                  color: AppColors.success,
                  leading: Icon(
                    Icons.check_circle_outline,
                    size: 14,
                    color: AppColors.success,
                  ),
                  label: 'Analyzed',
                )
              else if (analysisStatus == 'processing')
                _statusChip(
                  color: AppColors.warning,
                  leading: SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation(AppColors.warning),
                    ),
                  ),
                  label: 'Analyzing',
                )
              else
                TextButton.icon(
                  onPressed: () => _reanalyzeDocument(record),
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text(
                    'Analyze now',
                    style: TextStyle(fontSize: 12),
                  ),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              const Divider(height: 1),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  if (hasAnalysis)
                    _buildActionButton(
                      icon: Icons.visibility_outlined,
                      label: 'View analysis',
                      onPressed: () => _openAnalysis(record),
                    ),
                  _buildActionButton(
                    icon: Icons.download_outlined,
                    label: 'Download',
                    onPressed: () => _downloadDocument(
                      '${record['file_hash']}',
                      '${record['filename'] ?? 'document'}',
                    ),
                  ),
                  _buildActionButton(
                    icon: Icons.delete_outline,
                    label: 'Delete',
                    color: AppColors.error,
                    onPressed: () => _deleteDocument(
                      '${record['file_hash']}',
                      '${record['filename'] ?? 'this document'}',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _statusChip({
    required Color color,
    required Widget leading,
    required String label,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          leading,
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionButton({
    required IconData icon,
    required String label,
    required VoidCallback onPressed,
    Color? color,
  }) {
    return TextButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 18, color: color ?? AppColors.primary),
      label: Text(
        label,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: color ?? AppColors.primary,
        ),
      ),
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      ),
    );
  }

  void _openAnalysis(Map<String, dynamic> record) {
    final hash = record['file_hash'];
    if (hash == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => EnhancedAnalysisScreen(
          fileHash: '$hash',
          filename: '${record['filename'] ?? 'Document'}',
        ),
      ),
    );
  }

  Future<void> _reanalyzeDocument(Map<String, dynamic> record) async {
    try {
      _showSnackBar('Starting analysis...', isError: false);
      await MedicalService().reanalyzeRecord('${record['file_hash']}');
      await _store.refresh(quiet: true);
    } catch (e) {
      _showSnackBar('Analysis failed: ${_friendly(e)}', isError: true);
    }
  }

  /// Downloads the file, then opens the system "Save as" dialog so the user chooses where it goes
  /// (Downloads, Drive, a USB drive...). Nothing is written to the app's private folder.
  Future<void> _downloadDocument(String fileHash, String filename) async {
    try {
      _showSnackBar('Downloading...', isError: false);
      final content = await MedicalService().downloadMyMedicalFile(fileHash);
      // The name comes from the server: keep only its last path part.
      final safeName = filename.split(RegExp(r'[\\/]')).last.trim();
      final saved = await FilePicker.saveFile(
        dialogTitle: 'Save document',
        fileName: safeName.isEmpty ? fileHash : safeName,
        bytes: Uint8List.fromList(content),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      // Null: the user closed the dialog. Nothing was saved, so say nothing.
      if (saved != null) _showSnackBar('Saved to your device', isError: false);
    } catch (e) {
      _showSnackBar('Download failed: ${_friendly(e)}', isError: true);
    }
  }

  Future<void> _deleteDocument(String fileHash, String filename) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Delete Document?'),
        content: Text(
          'Are you sure you want to delete "$filename"? This action cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.error),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    try {
      await MedicalService().deleteMedicalRecord(fileHash);
      _store.removeLocally(fileHash);
      _showSnackBar('Document deleted successfully', isError: false);
      unawaited(_store.refresh(quiet: true));
    } catch (e) {
      _showSnackBar('Delete failed: ${_friendly(e)}', isError: true);
    }
  }
}
