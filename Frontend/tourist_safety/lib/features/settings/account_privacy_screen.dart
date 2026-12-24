// lib/features/settings/account_privacy_screen.dart   (NEW)   route: /settings/privacy
//
// Consent review, assistant data sharing, data export request, account deletion.
// Backend contract (README, "Backend work"):
//   PUT    /auth/update-profile   {"consent": {...}}      (already used by updateMyProfileToNew)
//   POST   /auth/export-request                            -> emails the data to the account address
//   DELETE /auth/account                                   -> deletes the account and ALL its data
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/core/session/session_manager.dart';
import 'package:tourist_safety/features/ai/assistant/assistant_privacy.dart';
import 'package:tourist_safety/features/dev/dev_access.dart';
import 'package:tourist_safety/features/me/me_days_page.dart';
import 'package:tourist_safety/features/me/me_store.dart';
import 'package:tourist_safety/services/api_service.dart';
import 'package:tourist_safety/utils/app_colors.dart';
import 'package:tourist_safety/widgets/app_page.dart';

class AccountPrivacyScreen extends StatefulWidget {
  const AccountPrivacyScreen({super.key});

  @override
  State<AccountPrivacyScreen> createState() => _AccountPrivacyScreenState();
}

class _AccountPrivacyScreenState extends State<AccountPrivacyScreen> {
  static const _consentLabels = <String, (String, String)>{
    'share_with_police': (
      'Share with police',
      'Lets authorities see your details and location during an emergency.',
    ),
    'share_with_medical': (
      'Share medical information',
      'Lets responders see your medical conditions and documents.',
    ),
    'location_tracking': (
      'Location tracking',
      'Lets Saarthi estimate your safety score and share location with your groups.',
    ),
  };

  final ApiService _api = ApiService();
  Map<String, bool>? _consent; // null = the server did not tell us
  bool _loading = true;
  bool _shareWithAssistant = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final share = await AssistantPrivacy.shareProfile();
    Map<String, bool>? consent;
    try {
      final data = await _api.getMyProfile();
      final c = (data['profile'] as Map?)?['consent'] ?? data['consent'];
      if (c is Map)
        consent = {
          for (final e in c.entries) e.key.toString(): e.value == true,
        };
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _shareWithAssistant = share;
      _consent = consent;
      _loading = false;
    });
  }

  Future<void> _setConsent(String key, bool value) async {
    final before = Map<String, bool>.from(_consent!);
    setState(() => _consent![key] = value);
    try {
      await _api.updateMyProfileToNew({'consent': _consent});
    } catch (e) {
      if (!mounted) return;
      setState(() => _consent = before);
      _snack('Could not save that change. Please try again.');
    }
  }

  Future<void> _requestExport() async {
    setState(() => _busy = true);
    try {
      await _api.requestDataExport();
      _snack('We will email a copy of your data to your account address.');
    } catch (_) {
      _snack('Could not start the export. Please try again later.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteAccount() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final controller = TextEditingController();
        return StatefulBuilder(
          builder: (ctx, setLocal) => AlertDialog(
            title: const Text('Delete your account?'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'This permanently deletes your profile, itinerary, emergency contacts, medical information, '
                  'group memberships and chat history from our servers and from this phone. '
                  'It cannot be undone.',
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: controller,
                  onChanged: (_) => setLocal(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Type DELETE to confirm',
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: AppColors.error),
                onPressed: controller.text.trim() == 'DELETE'
                    ? () => Navigator.pop(ctx, true)
                    : null,
                child: const Text('Delete account'),
              ),
            ],
          ),
        );
      },
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await _api.deleteAccount();
      await SessionManager.instance.signOut(
        notifyServer: false,
      ); // account is gone: just wipe this phone
    } catch (_) {
      if (mounted) {
        setState(() => _busy = false);
        _snack(
          'Could not delete the account. Please try again, or contact support.',
        );
      }
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AppPage(
      title: 'Privacy & account',
      bodyBuilder: (context, inset) => _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: inset.copyWith(left: 20, right: 20),
              children: [
                _header('What you share'),
                if (_consent == null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      'Your sharing choices could not be loaded. Check your connection and reopen this screen.',
                      style: TextStyle(color: AppColors.textSecondary),
                    ),
                  )
                else
                  for (final e in _consentLabels.entries)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(e.value.$1),
                      subtitle: Text(e.value.$2),
                      value: _consent![e.key] ?? false,
                      onChanged: _busy ? null : (v) => _setConsent(e.key, v),
                    ),
                const SizedBox(height: 16),
                _header('Saarthi assistant'),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Use my health info and contacts'),
                  subtitle: const Text(
                    'When on, your name, medical conditions, emergency contacts and itinerary are sent with '
                    'each online question so answers can be personal. When off, only the question and an approximate location are sent.',
                  ),
                  value: _shareWithAssistant,
                  onChanged: (v) async {
                    setState(() => _shareWithAssistant = v);
                    await AssistantPrivacy.setShareProfile(v);
                  },
                ),
                const SizedBox(height: 16),
                _header('Your data'),
                DevSwitch(
                  MeStore.flag,
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Iconsax.location_tick),
                    title: const Text('Your days'),
                    subtitle: const Text('Where you were: see it, pause it, delete it'),
                    trailing: const Icon(Iconsax.arrow_right_3, size: 18),
                    onTap: () => Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => const MeDaysPage())),
                  ),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.download_outlined),
                  title: const Text('Request a copy of my data'),
                  onTap: _busy ? null : _requestExport,
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    Icons.delete_forever_outlined,
                    color: AppColors.error,
                  ),
                  title: Text(
                    'Delete my account',
                    style: TextStyle(color: AppColors.error),
                  ),
                  onTap: _busy ? null : _deleteAccount,
                ),
              ],
            ),
    );
  }

  Widget _header(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      text.toUpperCase(),
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.bold,
        letterSpacing: 1.2,
        color: AppColors.textSecondary,
      ),
    ),
  );
}
