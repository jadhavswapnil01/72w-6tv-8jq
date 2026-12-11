// NEW FILE  ->  lib/widgets/share_medical_sheet.dart
//
// The ONE medical-records share sheet. Replaces `_ShareMedicalRecordsSheet` in home_screen.dart
// and in medical_records_screen.dart (two copies that had drifted apart; the medical screen's
// copy was hard-coded white and unreadable in dark mode).
//
// Use:  ShareMedicalRecordsSheet.show(context, records);
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';

import '../app/theme/tokens.dart';
import '../services/medical_service.dart';
import 'app_feedback.dart';
import 'app_qr_code.dart';

class ShareMedicalRecordsSheet extends StatefulWidget {
  const ShareMedicalRecordsSheet({super.key, required this.records});

  final List<Map<String, dynamic>> records;

  static Future<void> show(BuildContext context, List<Map<String, dynamic>> records) =>
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => ShareMedicalRecordsSheet(records: records),
      );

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
      if (!mounted) return;
      setState(() {
        _creating = false;
        _token = '${result['access_token'] ?? ''}';
      });
    } catch (e) {
      debugPrint('[medical] share bundle: $e');
      if (!mounted) return;
      setState(() => _creating = false);
      AppFeedback.error(context, 'Could not create the link. Check your connection and try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final token = _token;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.xl,
        AppSpacing.sm,
        AppSpacing.xl,
        AppSpacing.xl + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: token == null ? _choose(theme, scheme) : _ready(theme, scheme, token),
      ),
    );
  }

  List<Widget> _choose(ThemeData theme, ColorScheme scheme) => [
        Text('Share medical records', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: AppSpacing.xs),
        Text(
          'Choose what a doctor can see. The link works for 24 hours.',
          style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: AppSpacing.lg),
        for (final record in widget.records)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _selected.contains(record['file_hash'] ?? ''),
            onChanged: (on) => setState(() {
              final hash = '${record['file_hash'] ?? ''}';
              on == true ? _selected.add(hash) : _selected.remove(hash);
            }),
            title: Text('${record['filename'] ?? 'Document'}', maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: Text(_kind(record['record_type'])),
          ),
        const SizedBox(height: AppSpacing.lg),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: _selected.isEmpty || _creating ? null : _create,
            child: _creating
                ? SizedBox(
                    height: 20,
                    width: 20,
                    child: CircularProgressIndicator(strokeWidth: 2, color: scheme.onPrimary),
                  )
                : Text(_selected.isEmpty ? 'Choose records to share' : 'Create share link (${_selected.length})'),
          ),
        ),
      ];

  List<Widget> _ready(ThemeData theme, ColorScheme scheme, String token) => [
        Text('Share link ready', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: AppSpacing.xs),
        Text(
          'Let a doctor scan the code, or send them the token.',
          style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: AppSpacing.lg),
        Center(
          child: SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: false, label: Text('Token'), icon: Icon(Icons.text_fields, size: 18)),
              ButtonSegment(value: true, label: Text('QR code'), icon: Icon(Icons.qr_code, size: 18)),
            ],
            selected: {_showQr},
            onSelectionChanged: (s) => setState(() => _showQr = s.first),
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        if (_showQr)
          Center(
            child: Container(
              padding: const EdgeInsets.all(AppSpacing.lg),
              // A light quiet zone, so cameras read it in dark mode too.
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: AppRadii.lgAll,
                border: Border.all(color: scheme.outlineVariant, width: 2),
              ),
              child: AppQrCode(token, semanticsLabel: 'Medical records share code'),
            ),
          )
        else
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(AppSpacing.lg),
            decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: AppRadii.mdAll),
            child: SelectableText(
              token,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13, fontFamily: 'monospace', fontWeight: FontWeight.w500),
            ),
          ),
        const SizedBox(height: AppSpacing.lg),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: () {
              HapticFeedback.selectionClick();
              Clipboard.setData(ClipboardData(text: token));
              AppFeedback.success(context, 'Token copied');
            },
            icon: const Icon(Iconsax.copy, size: 18),
            label: const Text('Copy token'),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        Row(
          children: [
            Icon(Iconsax.clock, size: 18, color: scheme.onSurfaceVariant),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                'The link stops working in 24 hours.',
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ];
}
