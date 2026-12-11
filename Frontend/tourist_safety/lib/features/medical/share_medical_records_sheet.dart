// lib/features/medical/share_medical_records_sheet.dart  (NEW)
//
// Replaces BOTH private `_ShareMedicalRecordsSheet` copies (home_screen.dart and
// medical_records_screen.dart). Based on Home's theme-aware version; also:
//  * capped at 90% of the screen height and scrollable (long lists no longer overflow),
//  * records without a hash are not offered,
//  * an empty token from the server is an error, not a blank QR code.
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:tourist_safety/features/medical/medical_documents.dart';
import 'package:tourist_safety/services/medical_service.dart';
import 'package:tourist_safety/utils/app_colors.dart';
import '../../widgets/app_qr_code.dart';

Future<void> showShareMedicalRecordsSheet(BuildContext context, List<Map<String, dynamic>> records) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => ShareMedicalRecordsSheet(records: records),
  );
}

class ShareMedicalRecordsSheet extends StatefulWidget {
  const ShareMedicalRecordsSheet({super.key, required this.records});

  final List<Map<String, dynamic>> records;

  @override
  State<ShareMedicalRecordsSheet> createState() => _ShareMedicalRecordsSheetState();
}

class _ShareMedicalRecordsSheetState extends State<ShareMedicalRecordsSheet> {
  final Set<String> _selectedHashes = {};
  bool _isCreatingBundle = false;
  String? _accessToken;
  bool _showQR = false;

  List<Map<String, dynamic>> get _shareable =>
      [for (final r in widget.records) if ('${r['file_hash'] ?? ''}'.isNotEmpty) r];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.9),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                margin: const EdgeInsets.only(top: 12, bottom: 8),
                width: 40,
                height: 4,
                decoration: BoxDecoration(color: scheme.outlineVariant, borderRadius: BorderRadius.circular(2)),
              ),
              Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: _accessToken == null ? _buildPicker(scheme) : _buildResult(theme, scheme),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildPicker(ColorScheme scheme) {
    return [
      Text('Share medical records',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppColors.textPrimary)),
      const SizedBox(height: 8),
      Text('Choose what a doctor can see. The link works for 24 hours.',
          style: TextStyle(fontSize: 14, color: AppColors.textSecondary)),
      const SizedBox(height: 20),
      for (final record in _shareable)
        CheckboxListTile(
          value: _selectedHashes.contains(record['file_hash']),
          onChanged: (value) => setState(() {
            final hash = '${record['file_hash']}';
            value == true ? _selectedHashes.add(hash) : _selectedHashes.remove(hash);
          }),
          title: Text(record['filename'] ?? 'Document',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
          subtitle: Text(medicalKindLabel(record['record_type']), style: const TextStyle(fontSize: 12)),
          controlAffinity: ListTileControlAffinity.leading,
        ),
      const SizedBox(height: 16),
      SizedBox(
        width: double.infinity,
        child: FilledButton(
          onPressed: _selectedHashes.isEmpty || _isCreatingBundle ? null : _createShareBundle,
          style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 16)),
          child: _isCreatingBundle
              ? SizedBox(
                  height: 20,
                  width: 20,
                  child: CircularProgressIndicator(color: scheme.onPrimary, strokeWidth: 2),
                )
              : Text(_selectedHashes.isEmpty
                  ? 'Choose records to share'
                  : 'Create share link (${_selectedHashes.length})'),
        ),
      ),
    ];
  }

  List<Widget> _buildResult(ThemeData theme, ColorScheme scheme) {
    final token = _accessToken!;
    return [
      Text('Share link ready',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppColors.textPrimary)),
      const SizedBox(height: 8),
      Text('Let a doctor scan the code, or send them the token.',
          style: TextStyle(fontSize: 14, color: AppColors.textSecondary)),
      const SizedBox(height: 24),
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Token'), icon: Icon(Icons.text_fields, size: 18)),
              ButtonSegment(value: true, label: Text('QR Code'), icon: Icon(Icons.qr_code, size: 18)),
            ],
            selected: {_showQR},
            onSelectionChanged: (selected) => setState(() => _showQR = selected.first),
          ),
        ],
      ),
      const SizedBox(height: 24),
      if (_showQR)
        Center(
          child: Container(
            padding: const EdgeInsets.all(16),
            // A light quiet zone, so cameras read it in dark mode too.
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: scheme.outlineVariant, width: 2),
            ),
            child: AppQrCode(token, semanticsLabel: 'Medical records share code'),
          ),
        )
      else
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(12)),
          child: SelectableText(
            token,
            style: const TextStyle(fontSize: 13, fontFamily: 'monospace', fontWeight: FontWeight.w500),
            textAlign: TextAlign.center,
          ),
        ),
      const SizedBox(height: 16),
      SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          onPressed: () {
            HapticFeedback.selectionClick();
            Clipboard.setData(ClipboardData(text: token));
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Token copied'), behavior: SnackBarBehavior.floating),
            );
          },
          icon: const Icon(Iconsax.copy, size: 18),
          label: const Text('Copy token'),
          style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 16)),
        ),
      ),
      const SizedBox(height: 12),
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.warning.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.warning.withValues(alpha: 0.35)),
        ),
        child: Row(
          children: [
            Icon(Iconsax.clock, color: AppColors.warning, size: 20),
            const SizedBox(width: 12),
            Expanded(child: Text('The link stops working in 24 hours.', style: theme.textTheme.bodySmall)),
          ],
        ),
      ),
    ];
  }

  Future<void> _createShareBundle() async {
    setState(() => _isCreatingBundle = true);
    try {
      final result = await MedicalService().createSharingBundle(
        bundleName: 'Medical Records - ${DateTime.now().toString().split(' ')[0]}',
        recordHashes: _selectedHashes.toList(),
        expiresHours: 24,
      );
      final token = '${result['access_token'] ?? ''}';
      if (token.isEmpty) throw const MedicalFailure.server("The server didn't return a share link. Try again.");
      if (mounted) {
        setState(() {
          _isCreatingBundle = false;
          _accessToken = token;
        });
      }
    } catch (e) {
      debugPrint('[medical] share bundle: $e');
      if (!mounted) return;
      setState(() => _isCreatingBundle = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e is MedicalFailure ? e.message : 'Could not create the link. Try again.'),
          backgroundColor: AppColors.error,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }
}
