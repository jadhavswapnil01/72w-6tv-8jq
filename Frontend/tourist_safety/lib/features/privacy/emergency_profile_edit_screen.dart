// lib/features/privacy/emergency_profile_edit_screen.dart
//
// Edit emergency contacts + medical conditions AFTER registration.
// Reuses EmergencyInfoScreen in `editMode` (see 3_patches/PATCH_emergency.md).
// Route: Routes.settingsEmergencyProfile ('/settings/emergency-profile').

import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/emergency.dart';
import 'package:tourist_safety/services/api_service.dart';
import 'package:tourist_safety/services/database_service.dart';
import 'package:tourist_safety/utils/app_colors.dart';
import 'package:tourist_safety/utils/app_snack.dart';
import 'package:tourist_safety/widgets/app_page.dart';

class EmergencyProfileEditScreen extends StatefulWidget {
  const EmergencyProfileEditScreen({super.key});

  @override
  State<EmergencyProfileEditScreen> createState() =>
      _EmergencyProfileEditScreenState();
}

class _EmergencyProfileEditScreenState
    extends State<EmergencyProfileEditScreen> {
  final _db = DatabaseService();
  final _api = ApiService();

  bool _loading = true;
  bool _saving = false;
  bool _dirty = false;
  String? _loadError;

  List<Map<String, dynamic>> _contacts = [];
  List<String> _conditions = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  String? _own;

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final user = await _db.getUserProfile();
      final id = user?.id;
      if (id == null) throw StateError('No signed-in profile');
      final contacts = await _db.getEmergencyContacts(id);
      final conditions = await _db.getMedicalConditions(id);
      if (!mounted) return;
      setState(() {
        _own = user?.phoneNumber;
        _contacts = contacts;
        _conditions = conditions
            .map((c) => c['condition_name'] as String)
            .toList();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = 'Could not load your saved details.';
        _loading = false;
      });
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await _api.updateEmergencyProfile(
        contacts: _contacts,
        conditions: _conditions,
      );
      try {
        await _api
            .syncUserDataFromServer(); // refresh the local cache from the server copy
      } catch (e) {
        debugPrint('[emergency-edit] saved, but local refresh failed: $e');
      }
      if (!mounted) return;
      _dirty = false;
      AppSnack.show(context, 'Saved');
      Navigator.of(context).pop();
    } on ApiException catch (e) {
      if (mounted) AppSnack.show(context, e.message, isError: true);
    } catch (_) {
      if (mounted) {
        AppSnack.show(
          context,
          'Could not save. Check your connection and try again.',
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _confirmDiscard() async {
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discard changes?'),
        content: const Text(
          'You have unsaved changes to your emergency details.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep editing'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (discard == true && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Scaffold(
        backgroundColor: AppColors.background,
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (_loadError != null) {
      return AppPage(
        title: 'Emergency profile',
        bodyBuilder: (context, inset) => Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _loadError!,
                style: TextStyle(color: AppColors.textSecondary),
              ),
              const SizedBox(height: 12),
              ElevatedButton(onPressed: _load, child: const Text('Retry')),
            ],
          ),
        ),
      );
    }

    return PopScope(
      canPop: !_dirty || _saving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmDiscard();
      },
      child: EmergencyInfoScreen(
        editMode: true,
        isBusy: _saving,
        saveLabel: 'Save changes',
        onNext: _save,
        ownNumber: _own,
        initialEmergencyContacts: _contacts,
        initialMedicalConditions: _conditions,
        onEmergencyContactsUpdated: (c) {
          _contacts = c;
          _dirty = true;
        },
        onMedicalConditionsUpdated: (c) {
          _conditions = c;
          _dirty = true;
        },
      ),
    );
  }
}
