// lib/features/medical/share_records_sheet.dart
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:tourist_safety/utils/app_snack.dart';
import 'package:tourist_safety/services/medical_service.dart';
import 'package:tourist_safety/utils/app_colors.dart';
import '../../widgets/app_qr_code.dart';

/// Bottom sheet that turns chosen medical records into a 24-hour share link (token and QR code).
/// One copy for Home and the Medical records screen: `ShareMedicalRecordsSheet.show(context, records)`.
class ShareMedicalRecordsSheet extends StatefulWidget {
  const ShareMedicalRecordsSheet({super.key, required this.records});

  final List<Map<String, dynamic>> records;

  static Future<void> show(BuildContext context, List<Map<String, dynamic>> records) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ShareMedicalRecordsSheet(records: records),
    );
  }

  @override
  State<ShareMedicalRecordsSheet> createState() => _ShareMedicalRecordsSheetState();
}

class _ShareMedicalRecordsSheetState extends State<ShareMedicalRecordsSheet> {
  final Set<String> _selected = {};
  bool _creating = false;
  String? _token;
  bool _showQr = false;

  static String _kind(Object? v) {
    final s = '${v ?? 'medical record'}'.replaceAll('_', ' ').trim();
    return s.isEmpty ? 'Medical record' : '${s[0].toUpperCase()}${s.substring(1)}';
  }

  Future<void> _create() async {
    setState(() => _creating = true);
    try {
      final result = await MedicalService().createSharingBundle(
        bundleName: 'Medical Records - ${DateTime.now().toString().split(' ')[0]}',
        recordHashes: _selected.toList(),
        expiresHours: 24,
      );
      final token = result['access_token'];
      if (token is! String || token.isEmpty) throw StateError('The server sent no token');
      if (!mounted) return;
      setState(() {
        _creating = false;
        _token = token;
      });
    } catch (e) {
      debugPrint('[medical] share bundle: $e');
      if (!mounted) return;
      setState(() => _creating = false);
      AppSnack.show(context, 'Could not create the link. Check your connection and try again.', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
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
                  children: _token == null ? _pickRecords(scheme) : _shareLink(scheme),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _pickRecords(ColorScheme scheme) {
    return [
      Text('Share medical records',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppColors.textPrimary)),
      const SizedBox(height: 8),
      Text('Choose what a doctor can see. The link works for 24 hours.',
          style: TextStyle(fontSize: 14, color: AppColors.textSecondary)),
      const SizedBox(height: 20),
      if (widget.records.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Text('There are no records to share yet.', style: TextStyle(color: AppColors.textSecondary)),
        ),
      for (final record in widget.records)
        CheckboxListTile(
          value: _selected.contains(record['file_hash'] ?? ''),
          onChanged: (value) => setState(() {
            final hash = '${record['file_hash'] ?? ''}';
            value == true ? _selected.add(hash) : _selected.remove(hash);
          }),
          title: Text(
            record['filename'] ?? 'Document',
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
          ),
          subtitle: Text(_kind(record['record_type']), style: const TextStyle(fontSize: 12)),
          controlAffinity: ListTileControlAffinity.leading,
        ),
      const SizedBox(height: 16),
      SizedBox(
        width: double.infinity,
        child: FilledButton(
          onPressed: _selected.isEmpty || _creating ? null : _create,
          style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 16)),
          child: _creating
              ? SizedBox(height: 20, width: 20, child: CircularProgressIndicator(color: scheme.onPrimary, strokeWidth: 2))
              : Text(_selected.isEmpty ? 'Choose records to share' : 'Create share link (${_selected.length})'),
        ),
      ),
    ];
  }

  List<Widget> _shareLink(ColorScheme scheme) {
    final token = _token!;
    return [
      Text('Share link ready',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppColors.textPrimary)),
      const SizedBox(height: 8),
      Text('Let a doctor scan the code, or send them the token.',
          style: TextStyle(fontSize: 14, color: AppColors.textSecondary)),
      const SizedBox(height: 24),
      Center(
        child: SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: false, label: Text('Token'), icon: Icon(Icons.text_fields, size: 18)),
            ButtonSegment(value: true, label: Text('QR Code'), icon: Icon(Icons.qr_code, size: 18)),
          ],
          selected: {_showQr},
          onSelectionChanged: (selection) => setState(() => _showQr = selection.first),
        ),
      ),
      const SizedBox(height: 24),
      if (_showQr)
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
            AppSnack.show(context, 'Token copied');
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
            Expanded(child: Text('The link stops working in 24 hours.', style: Theme.of(context).textTheme.bodySmall)),
          ],
        ),
      ),
    ];
  }
}
