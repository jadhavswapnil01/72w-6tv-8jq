// lib/screens/groups/create_group_screen.dart

import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/widgets/app_feedback.dart';
import 'package:iconsax/iconsax.dart';
import 'package:tourist_safety/utils/app_colors.dart';
import 'package:tourist_safety/widgets/custom_button.dart';
import 'package:tourist_safety/widgets/custom_text_field.dart';
import 'package:tourist_safety/services/api_service.dart';
import 'package:tourist_safety/app/routes.dart';
import 'package:tourist_safety/widgets/app_page.dart';

class CreateGroupScreen extends StatefulWidget {
  const CreateGroupScreen({Key? key}) : super(key: key);

  @override
  State<CreateGroupScreen> createState() => _CreateGroupScreenState();
}

class _CreateGroupScreenState extends State<CreateGroupScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _descriptionController = TextEditingController();

  final ApiService _apiService = ApiService();

  bool _isLoading = false;
  String _visibility = 'INVITE_ONLY';
  int _proximityAlertMeters = 100;
  bool _autoShareSOS = true;
  bool _locationSharingEnabled = true;

  @override
  void dispose() {
    _nameController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  Future<void> _createGroup() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _isLoading = true;
    });

    try {
      final settings = {
        'proximity_alert_meters': _proximityAlertMeters,
        'auto_share_sos': _autoShareSOS,
        'location_sharing_enabled': _locationSharingEnabled,
        'description': _descriptionController.text.trim(),
      };

      final response = await _apiService.createGroup(
        name: _nameController.text.trim(),
        visibility: _visibility,
        settings: settings,
      ); // The server returns the group object on success (201).
      // Check for a key that must exist in a successful response, like 'group_id'.
      if (response.containsKey('group_id')) {
        _showSnackBar('Group created', isError: false);
        Navigator.pop(context, true); // Return true to indicate success
      } else {
        throw Exception('Failed to create group');
      }
    } catch (e) {
      _showSnackBar('Could not create the group. ${AppFeedback.friendly(e, fallback: 'Try again.')}', isError: true);
    } finally {
      setState(() {
        _isLoading = false;
      });
    }
  }

  void _showSnackBar(String message, {required bool isError}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? AppColors.error : AppColors.success,
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: isError ? 4 : 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AppPage(
      title: 'Create group',
      fallbackRoute: Routes.groups,
      bodyBuilder: (context, inset) => SingleChildScrollView(
        padding: inset.copyWith(left: 24, right: 24),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Group Icon
              Center(
                child: Container(
                  width: 80,
                  height: 80,
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.1),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Iconsax.people,
                    size: 40,
                    color: AppColors.primary,
                  ),
                ),
              ),

              const SizedBox(height: 32),

              // Group Name
              CustomTextField(
                controller: _nameController,
                hintText: 'Group Name',
                prefixIcon: Iconsax.edit,
                validator: (value) {
                  if (value == null || value.trim().isEmpty) {
                    return 'Group name is required';
                  }
                  if (value.trim().length < 2) {
                    return 'Group name must be at least 2 characters';
                  }
                  if (value.trim().length > 50) {
                    return 'Group name must be less than 50 characters';
                  }
                  return null;
                },
              ),

              const SizedBox(height: 16),

              // Description (Optional)
              CustomTextField(
                controller: _descriptionController,
                hintText: 'Description (Optional)',
                prefixIcon: Iconsax.document_text,
                maxLines: 3,
                maxLength: 200,
              ),

              const SizedBox(height: 24),

              // Visibility Settings
              _buildSectionTitle('Privacy Settings'),
              _buildVisibilitySelector(),

              const SizedBox(height: 24),

              // Safety Settings
              _buildSectionTitle('Safety Settings'),
              _buildSafetySettings(),

              const SizedBox(height: 40),

              // Create Button
              CustomButton(
                text: 'Create group',
                onPressed: _createGroup,
                isLoading: _isLoading,
                isEnabled: true,
              ),

              const SizedBox(height: 16),

              // Info Card
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: AppColors.primary.withValues(alpha: 0.2),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Iconsax.info_circle,
                          color: AppColors.primary,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'Group Features',
                          style: TextStyle(
                            color: AppColors.primary,
                            fontWeight: FontWeight.w600,
                            fontSize: 16,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    _buildFeatureItem('QR code invitations for easy joining'),
                    _buildFeatureItem('Live location sharing for safety'),
                    _buildFeatureItem('Group SOS alerts for emergencies'),
                    _buildFeatureItem('Proximity alerts to stay together'),
                    _buildFeatureItem('Secure encrypted communication'),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSectionTitle(String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w600,
          color: AppColors.textPrimary,
        ),
      ),
    );
  }

  /// A rounded card the tiles inside can paint their ripples on (a coloured Container would hide them).
  Widget _card({required Widget child}) => Material(
    color: AppColors.surface,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: BorderSide(color: AppColors.border.withValues(alpha: 0.5)),
    ),
    clipBehavior: Clip.antiAlias,
    child: child,
  );

  Widget _buildVisibilitySelector() {
    return _card(
      child: RadioGroup<String>(
        groupValue: _visibility,
        onChanged: (value) => setState(() => _visibility = value!),
        child: Column(
          children: [
            RadioListTile<String>(
              value: 'INVITE_ONLY',
              title: const Text('Invite only'),
              subtitle: const Text('Members can only join via invitation'),
              activeColor: AppColors.primary,
            ),
            const Divider(height: 1),
            RadioListTile<String>(
              value: 'PRIVATE',
              title: const Text('Private'),
              subtitle: const Text('Completely private group'),
              activeColor: AppColors.primary,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSafetySettings() {
    return _card(
      child: Column(
        children: [
          // Auto Share SOS
          SwitchListTile(
            value: _autoShareSOS,
            onChanged: (value) => setState(() => _autoShareSOS = value),
            title: const Text('Auto-Share SOS'),
            subtitle: const Text(
              'Automatically alert group members during SOS',
            ),
          ),

          const Divider(height: 1),

          // Location Sharing
          SwitchListTile(
            value: _locationSharingEnabled,
            onChanged: (value) =>
                setState(() => _locationSharingEnabled = value),
            title: const Text('Location sharing'),
            subtitle: const Text('Enable live location sharing features'),
          ),

          const Divider(height: 1),

          // Proximity Alert Distance
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Proximity Alert Distance: ${_proximityAlertMeters}m',
                  style: const TextStyle(
                    fontWeight: FontWeight.w500,
                    fontSize: 16,
                  ),
                ),
                const SizedBox(height: 8),
                Slider(
                  value: _proximityAlertMeters.toDouble(),
                  min: 50,
                  max: 500,
                  divisions: 9,
                  label: '${_proximityAlertMeters}m',
                  onChanged: (value) =>
                      setState(() => _proximityAlertMeters = value.round()),
                  activeColor: AppColors.primary,
                ),
                Text(
                  'Get notified when members are too far away',
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 14,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFeatureItem(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Iconsax.tick_circle, size: 16, color: AppColors.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(color: AppColors.primary, fontSize: 14),
            ),
          ),
        ],
      ),
    );
  }
}
