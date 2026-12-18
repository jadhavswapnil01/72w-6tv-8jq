// lib/features/medical/medical_documents.dart  (NEW)
//
// The one place that decides which files a medical document can be, how it is picked and
// uploaded. Home, the Medical screen and registration all use it, so they can no longer disagree.
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/features/medical/medical_records_store.dart';
import 'package:tourist_safety/features/medical/medical_uploads.dart';
import 'package:tourist_safety/services/database_service.dart';
import 'package:tourist_safety/utils/app_colors.dart';
import 'package:tourist_safety/widgets/medical_upload_progress_dialog.dart';
import 'package:tourist_safety/core/photos/photo_editor.dart';

/// What Home already allowed (the widest set that shipped). Confirm against the backend's
/// /medical/upload before narrowing or widening: change it here only.
const kMedicalDocumentExtensions = ['jpg', 'jpeg', 'png', 'pdf', 'doc', 'docx'];

/// "medical_record" -> "Medical record".
String medicalKindLabel(Object? v) {
  final s = '${v ?? 'medical record'}'.replaceAll('_', ' ').trim();
  return s.isEmpty ? 'Medical record' : '${s[0].toUpperCase()}${s.substring(1)}';
}

/// "just now", "5 min ago", "3 h ago", "2 d ago".
String medicalAgoLabel(DateTime at, {DateTime? now}) {
  final d = (now ?? DateTime.now()).difference(at);
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  return '${d.inDays} d ago';
}

/// A picked medical document: its name and where it is on the phone.
typedef MedicalPick = ({String name, String path});

/// Lets the user pick one medical document (photo, PDF or Word); a photo opens in the editor first.
/// Null when cancelled or on error.
Future<MedicalPick?> pickMedicalDocument(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  final List<PlatformFile> picked;
  try {
    picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: kMedicalDocumentExtensions,
    );
  } catch (e) {
    debugPrint('[medical] file picker: $e');
    messenger.showSnackBar(SnackBar(
      content: const Text('Could not open your files.'),
      backgroundColor: AppColors.error,
      behavior: SnackBarBehavior.floating,
    ));
    return null;
  }
  if (picked.isEmpty || picked.single.path == null) return null;
  final one = picked.single;
  // A photo of a report or prescription: crop it to the page, turn it upright, hide what should not go.
  if (PhotoEditor.isPhoto(one.path!) && context.mounted) {
    final edited = await PhotoEditor.edit(context, one.path!);
    if (edited != null) return (name: one.name.replaceAll(RegExp(r'\.[^.]+$'), '.jpg'), path: edited);
  }
  return (name: one.name, path: one.path!);
}

/// Pick, upload with the progress dialog, then refresh the shared list.
/// True when the document went up and was analysed (or analysis is still running).
Future<bool> uploadMedicalDocumentFlow(BuildContext context) async {
  // One batch at a time: while one is still being read, show it instead.
  if (MedicalUploads.instance.running) {
    await watchMedicalUploads(context);
    return false;
  }
  final file = await pickMedicalDocument(context);
  if (file == null || !context.mounted) return false;
  final messenger = ScaffoldMessenger.of(context);
  final token = await DatabaseService().getValidAuthToken();
  if (!context.mounted) return false;
  if (token == null || token.isEmpty) {
    messenger.showSnackBar(SnackBar(
      content: const Text('Sign in again to upload documents.'),
      backgroundColor: AppColors.error,
      behavior: SnackBarBehavior.floating,
    ));
    return false;
  }
  final failed = await showDialog<List<Map<String, dynamic>>>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: MedicalUploadProgressDialog(
        documents: [
          {'file_name': file.name, 'file_path': file.path, 'record_type': 'medical_record'},
        ],
        token: token,
        canLeave: true,
      ),
    ),
  );
  // null: "Continue later". The upload goes on and its notification follows.
  if (failed == null) {
    messenger.showSnackBar(const SnackBar(
      content: Text('Saarthi keeps reading it. You will get a notification when it is done.'),
      behavior: SnackBarBehavior.floating,
    ));
    return false;
  }
  await MedicalRecordsStore.instance.refresh();
  return failed.isEmpty;
}

/// Opens the progress of the upload that is running (from the records screen's banner).
Future<void> watchMedicalUploads(BuildContext context) async {
  if (!MedicalUploads.instance.running) return;
  await showDialog<List<Map<String, dynamic>>>(
    context: context,
    builder: (_) => const MedicalUploadProgressDialog(documents: [], token: '', canLeave: true),
  );
}

/// A card while documents are being read away from their dialog: the step it is at, a tap to watch.
class MedicalUploadBanner extends StatelessWidget {
  const MedicalUploadBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final u = MedicalUploads.instance;
    return ListenableBuilder(
      listenable: u,
      builder: (context, _) {
        if (!u.running || u.documents.isEmpty || u.watchers > 0) return const SizedBox.shrink();
        final doc = u.documents[u.current.clamp(0, u.documents.length - 1)];
        final scheme = Theme.of(context).colorScheme;
        return Material(
          color: scheme.surfaceContainerHigh,
          elevation: 3,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => watchMedicalUploads(context),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.description_outlined, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          u.documents.length == 1
                              ? 'Reading ${doc.fileName}'
                              : 'Reading ${u.current + 1} of ${u.documents.length}: ${doc.fileName}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(doc.stage, style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(value: doc.progress, minHeight: 4),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
