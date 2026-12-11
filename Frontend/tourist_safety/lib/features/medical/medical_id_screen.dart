// lib/features/medical/medical_id_screen.dart  (NEW)
//
// An offline Medical ID: everything comes from the phone's own database, so it works with no
// signal. Name, nationality, DTID, medical conditions and emergency contacts are the ones already
// saved at registration; blood type, allergies, medicines and notes are typed here (Edit) and
// saved in app_settings.
//
// Open it with:
//   Navigator.push(context, MaterialPageRoute(builder: (_) => const MedicalIdScreen()));
//
// NOT done here (needs native Android, see the notes): showing it on the lock screen.
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/features/emergency/emergency_numbers.dart';
import 'package:tourist_safety/services/database_service.dart';
import 'package:tourist_safety/utils/app_colors.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:tourist_safety/widgets/app_page.dart';

class MedicalIdScreen extends StatefulWidget {
  const MedicalIdScreen({super.key});

  @override
  State<MedicalIdScreen> createState() => _MedicalIdScreenState();
}

class _MedicalIdScreenState extends State<MedicalIdScreen> {
  static const _key = 'medical_id_v1';
  static const bloodTypes = ['A+', 'A-', 'B+', 'B-', 'AB+', 'AB-', 'O+', 'O-'];

  bool _loading = true;
  String _name = '';
  String _nationality = '';
  String _dtid = '';
  List<String> _conditions = const [];
  List<Map<String, dynamic>> _contacts = const [];
  Map<String, dynamic> _extra = {}; // blood_type, allergies, medications, notes
  EmergencyNumbers _numbers = EmergencyNumbers.fallback;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final db = DatabaseService();
    try {
      final user = await db.getUserProfile();
      final id = user?.id;
      final List<Map<String, dynamic>> conditions = id == null
          ? const []
          : await db.getMedicalConditions(id);
      final List<Map<String, dynamic>> contacts = id == null
          ? const []
          : await db.getEmergencyContacts(id);
      final raw = await db.getSetting(_key);
      final extra = raw == null || raw.isEmpty
          ? <String, dynamic>{}
          : Map<String, dynamic>.from(jsonDecode(raw) as Map);
      final numbers = await EmergencyNumbers.resolve();
      if (!mounted) return;
      setState(() {
        _name = user?.fullName ?? '';
        _nationality = user?.nationality ?? '';
        _dtid = id != null && id.startsWith('DTID-') ? id : '';
        _conditions = [for (final c in conditions) '${c['condition_name']}'];
        _contacts = contacts;
        _extra = extra;
        _numbers = numbers;
        _loading = false;
      });
    } catch (e) {
      debugPrint('[medical-id] load: $e');
      if (mounted) setState(() => _loading = false);
    }
  }

  String _text(String key) => '${_extra[key] ?? ''}'.trim();

  Future<void> _edit() async {
    final result = await showModalBottomSheet<Map<String, String>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _EditSheet(
        bloodType: _text('blood_type'),
        allergies: _text('allergies'),
        medications: _text('medications'),
        notes: _text('notes'),
      ),
    );
    if (result == null) return;
    await DatabaseService().saveSetting(_key, jsonEncode(result));
    if (mounted) setState(() => _extra = Map<String, dynamic>.from(result));
  }

  Future<void> _call(String phone) async {
    try {
      await launchUrl(
        Uri(scheme: 'tel', path: phone.replaceAll(RegExp(r'[^0-9+]'), '')),
      );
    } catch (e) {
      debugPrint('[medical-id] call: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppPage(
      title: 'Medical ID',
      actions: [
        TextButton(
          onPressed: _loading ? null : _edit,
          child: const Text('Edit'),
        ),
      ],
      bodyBuilder: (context, inset) => _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: inset,
              children: [
                _banner(),
                const SizedBox(height: 16),
                _card(
                  title: _name.isEmpty ? 'Traveller' : _name,
                  icon: Icons.badge_outlined,
                  rows: [
                    _row('Nationality', _nationality),
                    _row('Tourist ID', _dtid),
                  ],
                ),
                _card(
                  title: 'Medical',
                  icon: Icons.medical_information_outlined,
                  rows: [
                    _row('Blood type', _text('blood_type')),
                    _row('Allergies', _text('allergies')),
                    _row('Medicines', _text('medications')),
                    _row('Conditions', _conditions.join(', ')),
                    _row('Notes', _text('notes')),
                  ],
                ),
                _contactsCard(),
                FilledButton.icon(
                  onPressed: () => dialEmergency(_numbers.general),
                  icon: const Icon(Icons.call),
                  label: Text('Emergency  ${_numbers.general}'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.error,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                  ),
                ),
                TextButton(
                  onPressed: () => showEmergencyNumbersSheet(context),
                  child: const Text('All emergency numbers'),
                ),
              ],
            ),
    );
  }

  Widget _banner() => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: AppColors.infoSurface,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: AppColors.infoBorder),
    ),
    child: Row(
      children: [
        Icon(
          Icons.offline_pin_outlined,
          color: AppColors.infoContent,
          size: 20,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            'Saved on this phone. It works with no internet. Show it to a doctor or first responder.',
            style: TextStyle(fontSize: 12, color: AppColors.textPrimary),
          ),
        ),
      ],
    ),
  );

  Widget _row(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 100,
          child: Text(
            label,
            style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
          ),
        ),
        Expanded(
          child: Text(
            value.isEmpty ? 'Not set' : value,
            style: TextStyle(
              fontSize: 14,
              fontWeight: value.isEmpty ? FontWeight.normal : FontWeight.w600,
              color: value.isEmpty ? AppColors.textHint : AppColors.textPrimary,
            ),
          ),
        ),
      ],
    ),
  );

  Widget _card({
    required String title,
    required IconData icon,
    required List<Widget> rows,
  }) => Container(
    margin: const EdgeInsets.only(bottom: 16),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: AppColors.cardSurface,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: AppColors.border),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, color: AppColors.primary, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        ...rows,
      ],
    ),
  );

  Widget _contactsCard() => _card(
    title: 'Emergency contacts',
    icon: Icons.contact_phone_outlined,
    rows: _contacts.isEmpty
        ? [_row('Contacts', '')]
        : [
            for (final c in _contacts)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${c['name']}',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          Text(
                            '${c['relationship'] ?? ''} · ${c['phone_number'] ?? ''}',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: Icon(Icons.call_outlined, color: AppColors.primary),
                      tooltip: 'Call ${c['name']}',
                      onPressed: () => _call('${c['phone_number'] ?? ''}'),
                    ),
                  ],
                ),
              ),
          ],
  );
}

class _EditSheet extends StatefulWidget {
  const _EditSheet({
    required this.bloodType,
    required this.allergies,
    required this.medications,
    required this.notes,
  });

  final String bloodType, allergies, medications, notes;

  @override
  State<_EditSheet> createState() => _EditSheetState();
}

class _EditSheetState extends State<_EditSheet> {
  late String? _blood =
      _MedicalIdScreenState.bloodTypes.contains(widget.bloodType)
      ? widget.bloodType
      : null;
  late final _allergies = TextEditingController(text: widget.allergies);
  late final _medications = TextEditingController(text: widget.medications);
  late final _notes = TextEditingController(text: widget.notes);

  @override
  void dispose() {
    _allergies.dispose();
    _medications.dispose();
    _notes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(
        20,
        20,
        20,
        20 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Edit Medical ID',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: _blood,
                decoration: const InputDecoration(labelText: 'Blood type'),
                items: [
                  for (final b in _MedicalIdScreenState.bloodTypes)
                    DropdownMenuItem(value: b, child: Text(b)),
                ],
                onChanged: (v) => setState(() => _blood = v),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _allergies,
                decoration: const InputDecoration(
                  labelText: 'Allergies (e.g. penicillin, peanuts)',
                ),
                textCapitalization: TextCapitalization.sentences,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _medications,
                decoration: const InputDecoration(
                  labelText: 'Medicines you take',
                ),
                textCapitalization: TextCapitalization.sentences,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _notes,
                decoration: const InputDecoration(
                  labelText: 'Notes for a doctor',
                ),
                textCapitalization: TextCapitalization.sentences,
                maxLines: 3,
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.pop(context, {
                    'blood_type': _blood ?? '',
                    'allergies': _allergies.text.trim(),
                    'medications': _medications.text.trim(),
                    'notes': _notes.text.trim(),
                  }),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                  ),
                  child: const Text('Save on this phone'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
