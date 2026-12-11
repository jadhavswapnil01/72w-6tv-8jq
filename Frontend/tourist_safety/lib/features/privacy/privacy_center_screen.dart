// lib/features/privacy/privacy_center_screen.dart
//
// Settings > Privacy & data.  Route: Routes.settingsPrivacy ('/settings/privacy').
//   * review / change / withdraw each consent (saved immediately, same switch used to give it)
//   * edit emergency contacts + medical conditions
//   * download a copy of my data
//   * delete my account (in-app, as Google Play and the DPDP Act expect)
//
// pubspec:  flutter pub add share_plus url_launcher path_provider
// Server endpoints used: see 3_patches/PATCH_api_service.md and 5_backend/BACKEND_REQUIREMENTS.md

import 'dart:convert';

import 'package:cross_file/cross_file.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';
import 'package:tourist_safety/app/auth_state.dart';
import 'package:tourist_safety/features/ai/assistant/assistant_privacy.dart';
import 'package:tourist_safety/app/routes.dart';
import 'package:tourist_safety/features/privacy/account_service.dart';
import 'package:tourist_safety/features/privacy/consent_copy.dart';
import 'package:tourist_safety/features/privacy/consent_switches.dart';
import 'package:tourist_safety/services/api_service.dart';
import 'package:tourist_safety/services/database_service.dart';
import 'package:tourist_safety/utils/app_colors.dart';
import 'package:tourist_safety/utils/app_config.dart';
import 'package:tourist_safety/utils/app_snack.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:tourist_safety/widgets/app_page.dart';

class PrivacyCenterScreen extends StatefulWidget {
  const PrivacyCenterScreen({super.key});

  @override
  State<PrivacyCenterScreen> createState() => _PrivacyCenterScreenState();
}

class _PrivacyCenterScreenState extends State<PrivacyCenterScreen> {
  final _api = ApiService();
  final _db = DatabaseService();

  Map<String, bool> _consent = ConsentCopy.allOff();
  bool _shareWithAssistant = false;
  bool _loading = true;
  bool _loadedFromAnywhere = false;
  bool _savingConsent = false;
  bool _exporting = false;
  bool _deleting = false;

  @override
  void initState() {
    super.initState();
    _loadConsent();
  }

  Future<void> _loadConsent() async {
    setState(() => _loading = true);
    final share = await AssistantPrivacy.shareProfile();
    Map<String, bool>? loaded;

    try {
      final data = await _api.getMyConsent();
      loaded = ConsentCopy.normalise(data['consent'] ?? data);
    } catch (e) {
      debugPrint('[privacy] server consent unavailable: $e');
    }

    if (loaded == null) {
      final raw = await _db.getSetting('consent_json');
      if (raw != null) {
        try {
          loaded = ConsentCopy.normalise(jsonDecode(raw));
        } catch (_) {}
      }
    }

    if (!mounted) return;
    setState(() {
      _shareWithAssistant = share;
      _loadedFromAnywhere = loaded != null;
      _consent = loaded ?? ConsentCopy.allOff();
      _loading = false;
    });
  }

  Future<void> _setConsent(String key, bool value) async {
    if (_savingConsent) return;
    final previous = Map<String, bool>.from(_consent);
    setState(() {
      _consent[key] = value;
      _savingConsent = true;
    });
    try {
      await _api.updateMyConsent(_consent, ConsentCopy.version);
      await _db.saveSetting('consent_json', jsonEncode(_consent));
      await _db.saveSetting('consent_version', ConsentCopy.version);
      await _db.saveSetting(
        'consent_at',
        DateTime.now().toUtc().toIso8601String(),
      );
      if (!mounted) return;
      AppSnack.show(context, value ? 'Choice saved' : 'Consent withdrawn');
    } catch (e) {
      if (!mounted) return;
      setState(() => _consent = previous);
      AppSnack.show(
        context,
        'Could not save your choice. Check your connection and try again.',
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _savingConsent = false);
    }
  }

  Future<void> _exportData() async {
    if (_exporting) return;
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Download my data'),
        content: const Text(
          'This creates a file with the personal data we hold about you (profile, emergency '
          'contacts, medical information, itinerary, alerts). Anyone you send it to can read it, '
          'so share it only with apps and people you trust.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Create file'),
          ),
        ],
      ),
    );
    if (go != true || !mounted) return;

    setState(() => _exporting = true);
    try {
      final data = await _api.exportMyData();
      final file = await AccountService.writeExportFile(data);
      if (!mounted) return;
      await SharePlus.instance.share(
        ShareParams(files: [XFile(file.path)], subject: 'My Saarthi data'),
      );
    } catch (e) {
      if (mounted) {
        AppSnack.show(
          context,
          'Could not export your data right now. Please try again later.',
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _deleteAccount() async {
    if (_deleting) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => const _DeleteConfirmDialog(),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _deleting = true);
    try {
      await _api
          .deleteMyAccount(); // server first: never wipe the phone if the server refused
      await AccountService.wipeLocalData();
      // The router redirects signed-out users to the welcome screen.
      AuthState.instance.markSignedOut();
    } catch (e) {
      if (!mounted) return;
      setState(() => _deleting = false);
      AppSnack.show(
        context,
        'Your account was not deleted. Check your connection and try again, or use the web '
        'deletion link if the problem continues.',
        isError: true,
      );
    }
  }

  Future<void> _open(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && mounted)
      AppSnack.show(context, 'Could not open the link.', isError: true);
  }

  @override
  Widget build(BuildContext context) {
    return AppPage(
      title: 'Privacy & data',
      bodyBuilder: (context, inset) => _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: inset.copyWith(left: 20, right: 20),
              children: [
                _sectionTitle('Your consents'),
                Text(
                  'Each choice is separate and optional. Turn any of them off at any time; it '
                  'takes effect straight away.',
                  style: TextStyle(color: AppColors.textSecondary, height: 1.4),
                ),
                const SizedBox(height: 12),
                if (!_loadedFromAnywhere)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Row(
                      children: [
                        Icon(
                          Icons.cloud_off_outlined,
                          size: 18,
                          color: AppColors.warning,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Could not load your saved choices.',
                            style: TextStyle(color: AppColors.textSecondary),
                          ),
                        ),
                        TextButton(
                          onPressed: _loadConsent,
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                ConsentSwitches(
                  values: _consent,
                  enabled: !_savingConsent && !_deleting,
                  onChanged: _setConsent,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Share profile with Saarthi online assistant',
                  ),
                  subtitle: const Text(
                    'Always include health conditions, trip plans and location when asking Saarthi online.',
                  ),
                  value: _shareWithAssistant,
                  onChanged: _deleting
                      ? null
                      : (v) async {
                          setState(() => _shareWithAssistant = v);
                          await AssistantPrivacy.setShareProfile(v);
                        },
                ),
                const SizedBox(height: 16),
                _sectionTitle('Your information'),
                _ActionTile(
                  icon: Icons.contact_phone_outlined,
                  title: 'Emergency contacts & medical conditions',
                  subtitle: 'Add, change or remove them',
                  onTap: () => context.push(Routes.settingsEmergencyProfile),
                ),
                _ActionTile(
                  icon: Icons.folder_shared_outlined,
                  title: 'Medical records',
                  subtitle: 'View or delete uploaded documents',
                  onTap: () => context.push(Routes.medical),
                ),
                _ActionTile(
                  icon: Icons.download_outlined,
                  title: 'Download my data',
                  subtitle: _exporting
                      ? 'Preparing…'
                      : 'Get a copy of what we hold about you',
                  onTap: _exporting ? null : _exportData,
                ),
                if (AppConfig.privacyPolicyUrl.isNotEmpty)
                  _ActionTile(
                    icon: Icons.policy_outlined,
                    title: 'Privacy policy',
                    subtitle: 'How your data is used and kept',
                    onTap: () => _open(AppConfig.privacyPolicyUrl),
                  ),
                if (AppConfig.grievanceEmail.isNotEmpty)
                  _ActionTile(
                    icon: Icons.mail_outline,
                    title: 'Questions or complaints',
                    subtitle: AppConfig.grievanceEmail,
                    onTap: () => _open('mailto:${AppConfig.grievanceEmail}'),
                  ),
                const SizedBox(height: 24),
                _sectionTitle('Delete account'),
                _ActionTile(
                  icon: Icons.delete_forever_outlined,
                  title: 'Delete my account and data',
                  subtitle: _deleting ? 'Deleting…' : 'This cannot be undone',
                  destructive: true,
                  onTap: _deleting ? null : _deleteAccount,
                ),
                if (AppConfig.accountDeletionUrl.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: TextButton(
                      onPressed: () => _open(AppConfig.accountDeletionUrl),
                      child: const Text(
                        'Can’t open the app? Request deletion on the web',
                      ),
                    ),
                  ),
              ],
            ),
    );
  }

  Widget _sectionTitle(String text) => Padding(
    padding: const EdgeInsets.only(top: 8, bottom: 8),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.bold,
        color: AppColors.textPrimary,
      ),
    ),
  );
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.destructive = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final color = destructive ? AppColors.error : AppColors.primary;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: destructive
              ? AppColors.error.withValues(alpha: 0.4)
              : AppColors.border,
        ),
      ),
      child: ListTile(
        onTap: onTap,
        leading: Icon(icon, color: color),
        title: Text(
          title,
          style: TextStyle(
            fontWeight: FontWeight.w600,
            color: destructive ? AppColors.error : AppColors.textPrimary,
          ),
        ),
        subtitle: Text(
          subtitle,
          style: TextStyle(color: AppColors.textSecondary),
        ),
        trailing: Icon(Icons.chevron_right, color: AppColors.textSecondary),
      ),
    );
  }
}

/// Owns its own TextEditingController so it is disposed only after the dialog is fully gone.
class _DeleteConfirmDialog extends StatefulWidget {
  const _DeleteConfirmDialog();

  @override
  State<_DeleteConfirmDialog> createState() => _DeleteConfirmDialogState();
}

class _DeleteConfirmDialogState extends State<_DeleteConfirmDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool get _confirmed => _controller.text.trim().toUpperCase() == 'DELETE';

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Delete your account?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // VERIFY: align this list with what the backend really deletes / must retain by law.
          const Text(
            'This permanently removes your profile, emergency contacts, medical information, '
            'itinerary and uploaded documents from our servers and from this phone, and signs '
            'you out. Group memberships end. Some records may be kept where the law requires it.',
          ),
          const SizedBox(height: 16),
          const Text('Type DELETE to confirm:'),
          const SizedBox(height: 8),
          TextField(
            controller: _controller,
            autofocus: true,
            textCapitalization: TextCapitalization.characters,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              hintText: 'DELETE',
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: _confirmed ? () => Navigator.pop(context, true) : null,
          child: Text(
            'Delete',
            style: TextStyle(color: _confirmed ? AppColors.error : null),
          ),
        ),
      ],
    );
  }
}
