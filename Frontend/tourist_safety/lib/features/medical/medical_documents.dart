// lib/features/medical/medical_documents.dart  (NEW)
//
// The one place that decides which files a medical document can be, how it is picked and
// uploaded. Home, the Medical screen and registration all use it, so they can no longer disagree.
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/features/medical/medical_records_store.dart';
import 'package:tourist_safety/services/database_service.dart';
import 'package:tourist_safety/utils/app_colors.dart';
import 'package:tourist_safety/widgets/medical_upload_progress_dialog.dart';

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

/// Lets the user pick one medical document (photo, PDF or Word). Null when cancelled or on error.
Future<PlatformFile?> pickMedicalDocument(BuildContext context) async {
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
  return picked.single;
}

/// Pick, upload with the progress dialog, then refresh the shared list.
/// True when the document went up and was analysed (or analysis is still running).
Future<bool> uploadMedicalDocumentFlow(BuildContext context) async {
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
  final uploaded = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: MedicalUploadProgressDialog(
        documents: [
          {'file_name': file.name, 'file_path': file.path, 'record_type': 'medical_record'},
        ],
        token: token,
      ),
    ),
  );
  await MedicalRecordsStore.instance.refresh();
  return uploaded == true;
}
