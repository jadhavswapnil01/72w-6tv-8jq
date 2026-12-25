// lib/emergency.dart
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/features/privacy/consent_copy.dart';
import 'package:tourist_safety/features/privacy/consent_switches.dart';
import 'package:tourist_safety/screens/auth/registration_chrome.dart';
import 'package:tourist_safety/services/draft_file_store.dart';
import 'package:tourist_safety/utils/app_colors.dart';
import 'package:tourist_safety/utils/app_snack.dart';
import 'package:tourist_safety/widgets/app_feedback.dart';
import 'package:tourist_safety/utils/phone_utils.dart';
import 'package:tourist_safety/utils/validators.dart';
import 'package:tourist_safety/widgets/phone_input_field.dart';
import 'package:tourist_safety/features/medical/medical_documents.dart';
import 'package:tourist_safety/widgets/two_column_grid.dart';

// A simple data model for an Emergency Contact
class EmergencyContact {
  String name;
  String phoneNumber;
  String relationship;

  EmergencyContact({
    required this.name,
    required this.phoneNumber,
    required this.relationship,
  });

  Map<String, dynamic> toJson() {
    return {
      'name': name,
      'phone_number': phoneNumber,
      'relationship': relationship,
      'priority': 1,
    };
  }

  factory EmergencyContact.fromJson(Map<String, dynamic> json) {
    return EmergencyContact(
      name: json['name'] ?? '',
      phoneNumber: json['phone_number'] ?? json['phoneNumber'] ?? '',
      relationship: json['relationship'] ?? '',
    );
  }
}

// A simple data model for a Medical Condition
class MedicalCondition {
  final String name;
  final IconData icon;
  bool isSelected;

  MedicalCondition({
    required this.name,
    required this.icon,
    this.isSelected = false,
  });
}

class EmergencyInfoScreen extends StatefulWidget {
  final VoidCallback onNext;
  final List<Map<String, dynamic>>? initialEmergencyContacts;
  final List<String>? initialMedicalConditions;
  final Map<String, bool>? initialConsent;
  // NEW: Add these parameters
  final List<Map<String, dynamic>>? initialMedicalDocuments;
  final Function(List<Map<String, dynamic>>)? onEmergencyContactsUpdated;
  final Function(List<String>)? onMedicalConditionsUpdated;
  final Function(Map<String, bool>)? onConsentUpdated;
  // NEW: Add this parameter
  final Function(List<Map<String, dynamic>>)? onMedicalDocumentsUpdated;
  final bool editMode;
  final bool isBusy;
  final String saveLabel;

  /// Their own number: it is no emergency contact.
  final String? ownNumber;

  const EmergencyInfoScreen({
    super.key,
    required this.onNext,
    this.initialEmergencyContacts,
    this.initialMedicalConditions,
    this.initialConsent,
    // NEW: Add these
    this.initialMedicalDocuments,
    this.onEmergencyContactsUpdated,
    this.onMedicalConditionsUpdated,
    this.onConsentUpdated,
    this.onMedicalDocumentsUpdated,
    this.editMode = false,
    this.isBusy = false,
    this.saveLabel = 'Next: Complete Setup',
    this.ownNumber,
  });

  @override
  State<EmergencyInfoScreen> createState() => _EmergencyInfoScreenState();
}

class _EmergencyInfoScreenState extends State<EmergencyInfoScreen> {
  final GlobalKey<AnimatedListState> _listKey = GlobalKey<AnimatedListState>();
  final GlobalKey _topPanelKey = GlobalKey();
  double _topPadding = 120.0;

  late List<EmergencyContact> _emergencyContacts;
  late List<MedicalCondition> _medicalConditions;
  late List<Map<String, dynamic>> _medicalDocuments;
  late List<String> _customConditions;
  late Map<String, bool> _dataConsent;

  final TextEditingController _customConditionController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _initializeData();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final RenderBox? renderBox = _topPanelKey.currentContext?.findRenderObject() as RenderBox?;
      if (renderBox != null) {
        setState(() {
          _topPadding = renderBox.size.height + 24.0;
        });
      }
    });
  }

  void _initializeData() {
  // Initialize emergency contacts
  _emergencyContacts = [];
  if (widget.initialEmergencyContacts != null) {
    for (final contactData in widget.initialEmergencyContacts!) {
      _emergencyContacts.add(EmergencyContact.fromJson(contactData));
    }
  }

      _medicalDocuments = [];
    if (widget.initialMedicalDocuments != null) {
      _medicalDocuments = List.from(widget.initialMedicalDocuments!);
    }
  // REMOVED: Hardcoded contact initialization
  // Only add default contact if absolutely no contacts exist and it's a new user
  // if (_emergencyContacts.isEmpty) { ... }

  // Initialize medical conditions
  _medicalConditions = [
    MedicalCondition(name: 'Diabetes', icon: Icons.bloodtype_outlined),
    MedicalCondition(name: 'Heart Condition', icon: Icons.favorite_border),
    MedicalCondition(name: 'Asthma', icon: Icons.air),
    MedicalCondition(name: 'Allergies', icon: Icons.sick_outlined),
    MedicalCondition(name: 'Epilepsy', icon: Icons.flash_on),
    MedicalCondition(name: 'Hypertension', icon: Icons.speed_outlined),
  ];

  _customConditions = [];

  if (widget.initialMedicalConditions != null) {
    for (final conditionName in widget.initialMedicalConditions!) {
      final existingCondition = _medicalConditions.firstWhere(
        (c) => c.name.toLowerCase() == conditionName.toLowerCase(),
        orElse: () => MedicalCondition(name: '', icon: Icons.help),
      );
      if (existingCondition.name.isNotEmpty) {
        existingCondition.isSelected = true;
      } else {
        _customConditions.add(conditionName);
      }
    }
  }

  // Initialize consent: complete mutable copy; anything not explicitly granted is OFF.
  _dataConsent = ConsentCopy.normalise(widget.initialConsent);
}
  
  @override
  void dispose() {
    _customConditionController.dispose();
    super.dispose();
  }

// In _EmergencyInfoScreenState class, update _updateCallbacks method:

void _updateCallbacks() {
  // Update emergency contacts
  if (widget.onEmergencyContactsUpdated != null) {
    final contactsData = _emergencyContacts.map((contact) => contact.toJson()).toList();
    widget.onEmergencyContactsUpdated!(contactsData);
  }

  // Update medical conditions
  if (widget.onMedicalConditionsUpdated != null) {
    final allConditions = [
      ..._medicalConditions.where((c) => c.isSelected).map((c) => c.name),
      ..._customConditions,
    ];
    widget.onMedicalConditionsUpdated!(allConditions);
  }

  // Update consent
  if (widget.onConsentUpdated != null) {
    widget.onConsentUpdated!(_dataConsent);
  }
  
  // NEW: Update medical documents
  if (widget.onMedicalDocumentsUpdated != null) {
    widget.onMedicalDocumentsUpdated!(_medicalDocuments);
  }
}

// Call _updateCallbacks after each document operation:

Future<void> _pickMedicalDocument() async {
  try {
    final file = await pickMedicalDocument(context);
    if (file == null || !mounted) return;

    final saved = await DraftFileStore.persist(file.path, prefix: 'medical');
    final fileSize = await saved.length();
    if (!mounted) return;
    setState(() {
      _medicalDocuments.add({
        'file_path': saved.path,
        'file_name': file.name,
        'file_size': fileSize,
        'record_type': 'medical_record',
        'upload_date': DateTime.now().toIso8601String(),
      });
    });
    _updateCallbacks();
    AppSnack.show(context, 'Medical document added');
  } catch (e) {
    if (!mounted) return;
    AppSnack.show(context, 'Could not add the document. ${AppFeedback.friendly(e, fallback: 'Try again.')}', isError: true);
  }
}

void _removeMedicalDocument(int index) {
  final removed = _medicalDocuments[index];
  setState(() {
    _medicalDocuments.removeAt(index);
  });
  unawaited(DraftFileStore.deleteOne(removed['file_path'] as String?));
  _updateCallbacks();
}

  Widget _buildSection({required String title, required Widget child}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style:  TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.bold,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 16),
        child,
      ],
    );
  }

  void _addContact(EmergencyContact contact) {
    int insertIndex = _emergencyContacts.length;
    _emergencyContacts.add(contact);
    _listKey.currentState?.insertItem(insertIndex);
    _updateCallbacks();
  }

  void _removeContact(int index) {
    final removedItem = _emergencyContacts.removeAt(index);
    _listKey.currentState?.removeItem(
      index,
      (context, animation) => _buildContactTile(removedItem, index, animation),
      duration: const Duration(milliseconds: 300),
    );
    _updateCallbacks();
  }

  Widget _buildContactTile(EmergencyContact contact, int index, Animation<double> animation) {
    return SizeTransition(
      sizeFactor: animation,
      child: Card(
        elevation: 0,
        color: AppColors.surface,
        margin: const EdgeInsets.symmetric(vertical: 6.0),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: Padding(
          padding: const EdgeInsets.all(12.0),
          child: Row(
            children: [
               CircleAvatar(
                radius: 28,
                backgroundColor: AppColors.primary.withValues(alpha: 0.14),
                child: Icon(Icons.person, size: 30, color: AppColors.primary),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      contact.name,
                      style:  TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${contact.relationship} • ${PhoneUtils.display(contact.phoneNumber)}',
                      style:  TextStyle(color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Remove contact',
                icon: const Icon(Icons.delete_outline, color: AppColors.error),
                onPressed: () => _removeContact(index),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMedicalGrid() {
    return TwoColumnGrid(
      spacing: 12,
      runSpacing: 12,
      children: [
        for (final condition in _medicalConditions)
          _MedicalConditionCard(
            condition: condition,
            onTap: () {
              setState(() => condition.isSelected = !condition.isSelected);
              _updateCallbacks();
            },
          ),
        for (final (customIndex, name) in _customConditions.indexed)
          _CustomConditionCard(
            name: name,
            onDeleted: () {
              setState(() => _customConditions.removeAt(customIndex));
              _updateCallbacks();
            },
          ),
        _AddCustomConditionCard(onTap: _showAddCustomConditionDialog),
      ],
    );
  }

  void _showAddCustomConditionDialog() {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          scrollable: true,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          backgroundColor: AppColors.surface,
          title:  Text(
            'Add another condition',
            style: TextStyle(color: AppColors.textPrimary),
          ),
          content: TextField(
            controller: _customConditionController,
            style: TextStyle(color: AppColors.textPrimary),
            decoration: InputDecoration(
                hintText: "e.g., Penicillin Allergy",
                hintStyle: TextStyle(color: AppColors.textHint),
                enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: AppColors.border)),
            ),
            autofocus: true,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child:  Text(
                'Cancel',
                style: TextStyle(color: AppColors.textSecondary),
              ),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AppColors.primary),
              onPressed: () {
                if (_customConditionController.text.isNotEmpty) {
                  setState(() {
                    _customConditions.add(_customConditionController.text);
                  });
                  _customConditionController.clear();
                  Navigator.pop(context);
                  _updateCallbacks();
                }
              },
              child:  Text(
                'Add',
                style: TextStyle(color: AppColors.surface),
              ),
            ),
          ],
        );
      },
    );
  }

  bool _toldNoContact = false;

  /// Going on without a contact is allowed, once they know what it means.
  Future<void> _next() async {
    if (widget.editMode || _emergencyContacts.isNotEmpty || _toldNoContact) return widget.onNext();
    _toldNoContact = true;
    final add = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.contact_phone_outlined),
        title: const Text('Nobody to call yet'),
        content: const Text('In an emergency Saarthi tells the people you choose. Without one, SOS can only offer 112.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Later')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Add a contact')),
        ],
      ),
    );
    if (!mounted || add == null) return;
    add ? await _showAddContactDialog() : widget.onNext();
  }

  Future<void> _showAddContactDialog() async {
    final contact = await showDialog<EmergencyContact>(
      context: context,
      builder: (_) => _AddContactDialog(ownNumber: widget.ownNumber),
    );
    if (contact == null || !mounted) return;
    if (_emergencyContacts.any((c) => c.phoneNumber == contact.phoneNumber)) {
      AppSnack.show(context, 'That number is already in your list.', isError: true);
      return;
    }
    _addContact(contact);
  }

  Widget _buildMedicalDocumentsSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
             Text(
              'Medical documents (optional)',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: AppColors.textPrimary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppColors.primary.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.primary.withValues(alpha: 0.1)),
          ),
          child: Row(
            children: [
              Icon(Icons.info_outline, 
                color: AppColors.primary, 
                size: 20
              ),
              const SizedBox(width: 12),
               Expanded(
                child: Text(
                  'Upload medical records for emergency access by authorities',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        
        // Document list
        if (_medicalDocuments.isNotEmpty)
          ListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: _medicalDocuments.length,
            itemBuilder: (context, index) {
              final doc = _medicalDocuments[index];
              return Card(
                elevation: 0,
                color: AppColors.surface,
                margin: const EdgeInsets.only(bottom: 8),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                child: ListTile(
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child:  Icon(
                      Icons.description_outlined,
                      color: AppColors.primary,
                    ),
                  ),
                  title: Text(
                    doc['file_name'] ?? 'Document',
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${(doc['file_size'] / 1024).toStringAsFixed(1)} KB',
                    style:  TextStyle(
                      fontSize: 12,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  trailing: IconButton(
                    tooltip: 'Remove document',
                    icon: const Icon(Icons.delete_outline, color: AppColors.error),
                    onPressed: () => _removeMedicalDocument(index),
                  ),
                ),
              );
            },
          ),
        
        const SizedBox(height: 12),
        
        // Add document button
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            icon: const Icon(Icons.add_photo_alternate_outlined),
            label: Text(_medicalDocuments.isEmpty 
              ? 'Add Medical Document' 
              : 'Add Another Document'
            ),
            onPressed: _pickMedicalDocument,
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.primary,
              side:  BorderSide(color: AppColors.primary),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              padding: const EdgeInsets.symmetric(vertical: 12),
            ),
          ),
        ),
      ],
    );
  }


  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Stack(
        children: [
          SingleChildScrollView(
            child: Padding(
              padding: EdgeInsets.fromLTRB(20, _topPadding, 20, 100),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildSection(
                    title: 'Emergency contacts',
                    child: Column(
                      children: [
                        AnimatedList(
                          key: _listKey,
                          initialItemCount: _emergencyContacts.length,
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemBuilder: (context, index, animation) {
                            return _buildContactTile(
                              _emergencyContacts[index],
                              index,
                              animation,
                            );
                          },
                        ),
                        const SizedBox(height: 16),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            icon: const Icon(Icons.add),
                            label: const Text('Add a contact'),
                            onPressed: _showAddContactDialog,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.primary,
                              side:  BorderSide(color: AppColors.primary),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!widget.editMode) ...[
                    const SizedBox(height: 32),
                    _buildMedicalDocumentsSection(),
                  ],
                  const SizedBox(height: 32),
                  _buildSection(
                    title: 'Medical conditions',
                    child: _buildMedicalGrid(),
                  ),
                  if (!widget.editMode) ...[
                    const SizedBox(height: 32),
                    _buildSection(
                      title: 'Your privacy choices',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Each choice is optional and starts switched off. Turn on only what '
                            'you are comfortable with.',
                            style: TextStyle(color: AppColors.textSecondary, height: 1.4),
                          ),
                          const SizedBox(height: 12),
                          ConsentSwitches(
                            values: _dataConsent,
                            onChanged: (key, value) {
                              setState(() => _dataConsent[key] = value);
                              _updateCallbacks();
                            },
                          ),
                          Row(
                            children: [
                              Icon(Icons.lock_outline, size: 18, color: AppColors.textSecondary),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'You can change or withdraw these any time in Settings › Privacy & data.',
                                  style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          Positioned(
            key: _topPanelKey,
            top: 0, left: 0, right: 0,
            child: widget.editMode
                ? const SafeArea(
                    child: Padding(
                      padding: EdgeInsets.only(left: 16.0, right: 16.0, top: 16.0),
                      child: _EditHeader(title: 'Emergency contacts & health'),
                    ),
                  )
                : const RegistrationHeader(step: RegistrationSteps.emergency),
          ),
        ],
      ),
      bottomNavigationBar: RegistrationAction(
        label: widget.saveLabel,
        onPressed: _next,
        busy: widget.isBusy,
      ),
    );
  }
}

class _AddContactDialog extends StatefulWidget {
  const _AddContactDialog({this.ownNumber});

  final String? ownNumber;

  @override
  State<_AddContactDialog> createState() => _AddContactDialogState();
}

class _AddContactDialogState extends State<_AddContactDialog> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _relation = TextEditingController();
  final _phone = PhoneFieldController();
  bool _own = false;

  @override
  void dispose() {
    _name.dispose();
    _relation.dispose();
    _phone.dispose();
    super.dispose();
  }

  InputDecoration _decoration(String label) => InputDecoration(
        labelText: label,
        labelStyle: TextStyle(color: AppColors.textSecondary),
        enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: AppColors.border)),
        focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: AppColors.primary)),
      );

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    if (_phone.e164 == widget.ownNumber) {
      setState(() => _own = true);
      return;
    }
    Navigator.pop(
      context,
      EmergencyContact(
        name: Validators.cleanName(_name.text),
        phoneNumber: _phone.e164!,
        relationship: _relation.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(color: AppColors.textPrimary);
    return AlertDialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text('Add a contact', style: TextStyle(color: AppColors.textPrimary)),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _name,
                style: style,
                decoration: _decoration('Name'),
                textCapitalization: TextCapitalization.words,
                validator: Validators.validateName,
              ),
              const SizedBox(height: 8),
              PhoneInputField(controller: _phone, hintText: 'Phone number'),
              if (_own)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    'That is your own number. Who should hear from you in an emergency?',
                    style: TextStyle(fontSize: 12.5, color: AppColors.errorText),
                  ),
                ),
              TextFormField(
                controller: _relation,
                style: style,
                decoration: _decoration('Relationship'),
                textCapitalization: TextCapitalization.sentences,
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Relationship is required' : null,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('Cancel', style: TextStyle(color: AppColors.textSecondary)),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(backgroundColor: AppColors.primary),
          onPressed: _save,
          child: Text('Save', style: TextStyle(color: AppColors.surface)),
        ),
      ],
    );
  }
}

class _EditHeader extends StatelessWidget {
  const _EditHeader({required this.title});
  final String title;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 20,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Back',
            icon: Icon(Icons.arrow_back_ios_new, size: 18, color: AppColors.textPrimary),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 16,
                color: AppColors.textPrimary,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Icon(Icons.medical_services_outlined, color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }
}

class _MedicalConditionCard extends StatelessWidget {
  final MedicalCondition condition;
  final VoidCallback onTap;

  const _MedicalConditionCard({
    required this.condition,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final bool isSelected = condition.isSelected;
    final Color primaryColor = AppColors.primary;

    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isSelected ? primaryColor.withValues(alpha:0.1) : AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isSelected ? primaryColor : AppColors.border,
            width: 2,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(condition.icon, size: 28, color: primaryColor),
            const SizedBox(height: 8),
            Text(
              condition.name,
              style:  TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 14,
                color: AppColors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CustomConditionCard extends StatelessWidget {
  final String name;
  final VoidCallback onDeleted;

  const _CustomConditionCard({
    required this.name,
    required this.onDeleted,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha:0.1),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.primary, width: 2),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              name,
              style:  TextStyle(
                fontWeight: FontWeight.w500,
                color: AppColors.textPrimary,
              ),
            ),
          ),
          InkWell(
            onTap: onDeleted,
            child:  Icon(
              Icons.close,
              size: 18,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _AddCustomConditionCard extends StatelessWidget {
  final VoidCallback onTap;

  const _AddCustomConditionCard({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.border, width: 2),
        ),
        child:  Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.add, size: 28, color: AppColors.textSecondary),
            SizedBox(height: 8),
            Text(
              'Add another',
              style: TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 14,
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}