// lib/screens/profile/edit_profile_screen.dart

import 'package:tourist_safety/utils/validators.dart';
import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:iconsax/iconsax.dart';
import 'package:image_picker/image_picker.dart';
import 'package:tourist_safety/utils/app_colors.dart';
import 'package:tourist_safety/services/api_service.dart';
import 'package:tourist_safety/services/database_service.dart';
import 'package:tourist_safety/services/pending_ops_service.dart';
import 'package:tourist_safety/services/profile_photo_service.dart';
import 'package:tourist_safety/features/people/person_photos.dart';
import 'package:tourist_safety/widgets/app_feedback.dart';
import 'package:tourist_safety/widgets/app_page.dart';

class EditProfileScreen extends StatefulWidget {
  final Map<String, dynamic> currentData;
  final String? photoPath;

  const EditProfileScreen({
    super.key,
    required this.currentData,
    this.photoPath,
  });

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  final _formKey = GlobalKey<FormState>();
  final ApiService _apiService = ApiService();
  final DatabaseService _dbService = DatabaseService();

  late TextEditingController _nameController;
  late TextEditingController _emailController;

  /// The account signs in with this email, so the profile shows it but cannot change it.
  bool get _signInEmailSet =>
      ((widget.currentData['email'] as String?) ?? '').trim().isNotEmpty;
  late TextEditingController _nationalityController;
  final ProfilePhotoService _photoService = ProfilePhotoService();

  String? _selectedGender;
  File? _newProfilePhoto;
  String? _currentPhotoPath;
  bool _isSaving = false;
  bool _photoChanged = false;

  final List<String> _genderOptions = [
    'Male',
    'Female',
    'Other',
    'Prefer not to say',
  ];

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(
      text: widget.currentData['name'] ?? '',
    );
    _emailController = TextEditingController(
      text: widget.currentData['email'] ?? '',
    );
    _nationalityController = TextEditingController(
      text: widget.currentData['nationality'] ?? '',
    );
    _selectedGender = widget.currentData['gender'];
    _loadCurrentPhoto();
  }

  Future<void> _loadCurrentPhoto() async {
    try {
      final user = await _dbService.getUserProfile();
      if (user?.id == null) return;
      final path = await _photoService.getCachedPhotoPath(user!.id!);
      if (mounted && path != null) setState(() => _currentPhotoPath = path);
    } catch (e) {
      debugPrint('[edit-profile] photo: $e');
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _nationalityController.dispose();
    super.dispose();
  }

  Future<void> _pickImage(ImageSource source) async {
    Navigator.of(
      context,
    ).pop(); // close the source sheet first (cancelling the picker used to leave it open)
    final image = await ImagePicker().pickImage(
      source: source,
      imageQuality: 80,
      maxWidth: 1024,
      maxHeight: 1024,
    );
    if (image == null || !mounted) return;
    setState(() {
      _newProfilePhoto = File(image.path);
      _photoChanged = true;
    });
  }

  Future<void> _showImageSourceDialog() async {
    return showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(25.0)),
      ),
      builder: (context) => Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Update Profile Photo',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _buildImageSourceOption(
                  icon: Iconsax.gallery,
                  label: 'Gallery',
                  onTap: () => _pickImage(ImageSource.gallery),
                ),
                _buildImageSourceOption(
                  icon: Iconsax.camera,
                  label: 'Camera',
                  onTap: () => _pickImage(ImageSource.camera),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildImageSourceOption({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, size: 32, color: AppColors.primary),
          ),
          const SizedBox(height: 8),
          Text(label, style: TextStyle(color: AppColors.textSecondary)),
        ],
      ),
    );
  }

  Future<void> _saveProfile() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isSaving = true);

    try {
      // Upload new photo if changed
      if (_photoChanged && _newProfilePhoto != null) {
        final photoResponse = await _apiService.uploadProfilePhoto(
          _newProfilePhoto!,
        );

        if (photoResponse['success'] != true) {
          throw Exception('Failed to upload photo');
        }

        // ✅ ADD: Fetch and cache the new photo
        try {
          final user = await _dbService.getUserProfile();
          if (user?.id != null) {
            await _photoService.fetchAndCacheProfilePhoto(
              user!.id!,
              forceRefresh: true,
            );
            debugPrint('✅ Profile photo cached after upload');
            await PersonPhotos.instance.invalidate(user.id!);
          }
        } catch (photoError) {
          debugPrint('⚠️ Failed to cache photo: $photoError');
          // Don't block save if caching fails
        }
      }

      // Update profile data
      final updates = <String, dynamic>{};

      if (_nameController.text != widget.currentData['name']) {
        updates['name'] = _nameController.text;
      }

      if (!_signInEmailSet &&
          _emailController.text.trim() != (widget.currentData['email'] ?? '')) {
        updates['email'] = _emailController.text.trim();
      }

      if (_nationalityController.text != widget.currentData['nationality']) {
        updates['nationality'] = _nationalityController.text;
      }

      if (_selectedGender != widget.currentData['gender']) {
        updates['gender'] = _selectedGender;
      }

      if (updates.isNotEmpty) {
        await PendingOps.instance.enqueue(
          'profile.update',
          payload: updates,
          merge: true,
        );
        await PendingOps.instance.flush().timeout(
          const Duration(seconds: 10),
          onTimeout: () {},
        );
        if (mounted) _showSnackBar('Profile updated');
      } else if (_photoChanged) {
        if (mounted) _showSnackBar('Profile photo updated');
      } else {
        if (mounted) _showSnackBar('No changes to save');
      }

      // Sync local database
      await _apiService.syncUserDataFromServer();

      if (mounted) {
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        _showSnackBar('Failed to update profile: $e', isError: true);
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  void _showSnackBar(String message, {bool isError = false}) =>
      AppFeedback.show(
        context,
        message,
        kind: isError ? FeedbackKind.error : FeedbackKind.success,
      );

  @override
  Widget build(BuildContext context) {
    return AppPage(
      title: 'Edit profile',
      bodyBuilder: (context, inset) => Form(
        key: _formKey,
        child: ListView(
          padding: inset,
          children: [
            const SizedBox(height: 8),

            // Profile Photo Section
            Center(
              child: Column(
                children: [
                  GestureDetector(
                    onTap: _showImageSourceDialog,
                    child: Stack(
                      children: [
                        Container(
                          width: 120,
                          height: 120,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: AppColors.primary,
                              width: 3,
                            ),
                          ),
                          child: ClipOval(
                            child: _newProfilePhoto != null
                                ? Image.file(
                                    _newProfilePhoto!,
                                    fit: BoxFit.cover,
                                  )
                                : (widget.photoPath ?? _currentPhotoPath) !=
                                      null
                                ? Image.file(
                                    File(
                                      (widget.photoPath ?? _currentPhotoPath)!,
                                    ),
                                    fit: BoxFit.cover,
                                    cacheWidth: 360,
                                  )
                                : Icon(
                                    Iconsax.user,
                                    size: 60,
                                    color: AppColors.primary.withValues(
                                      alpha: 0.5,
                                    ),
                                  ),
                          ),
                        ),
                        Positioned(
                          bottom: 0,
                          right: 0,
                          child: Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: AppColors.primary,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: AppColors.background,
                                width: 2,
                              ),
                            ),
                            child: const Icon(
                              Iconsax.camera,
                              color: Colors.white,
                              size: 20,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Tap to change photo',
                    style: TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                  if (_photoChanged)
                    Container(
                      margin: const EdgeInsets.only(top: 8),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.success.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.success),
                      ),
                      child: const Text(
                        'Photo will be updated',
                        style: TextStyle(
                          color: AppColors.success,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
              ),
            ),

            const SizedBox(height: 32),

            // Name Field
            _buildTextField(
              controller: _nameController,
              label: 'Full Name',
              icon: Iconsax.user,
              validator: (value) {
                if (value == null || value.isEmpty) {
                  return 'Please enter your name';
                }
                return null;
              },
            ),

            const SizedBox(height: 16),

            // Email: the sign-in identity, so it is fixed once set (spec §5.16)
            _buildTextField(
              controller: _emailController,
              label: 'Email Address',
              icon: Iconsax.sms,
              keyboardType: TextInputType.emailAddress,
              readOnly: _signInEmailSet,
              helperText: _signInEmailSet
                  ? "You sign in with this email, so it can't be changed here."
                  : null,
              validator: (value) {
                if (_signInEmailSet || value == null || value.trim().isEmpty)
                  return null;
                return Validators.validateEmail(value);
              },
            ),

            const SizedBox(height: 16),

            // Gender Dropdown
            _buildDropdownField(
              label: 'Gender',
              icon: Iconsax.personalcard,
              value: _selectedGender,
              items: _genderOptions,
              onChanged: (value) {
                setState(() {
                  _selectedGender = value;
                });
              },
            ),

            const SizedBox(height: 16),

            // Nationality Field
            _buildTextField(
              controller: _nationalityController,
              label: 'Nationality',
              icon: Iconsax.global,
            ),

            const SizedBox(height: 32),

            // Save Button
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _isSaving ? null : _saveProfile,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: AppColors.onPrimary,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: _isSaving
                    ? const SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(
                          color: Colors.white,
                          strokeWidth: 2,
                        ),
                      )
                    : const Text(
                        'Save Changes',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
              ),
            ),

            const SizedBox(height: 16),

            // Cancel Button
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: () => Navigator.pop(context),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.textSecondary,
                  side: BorderSide(color: AppColors.border),
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Text('Cancel'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTextField({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    TextInputType? keyboardType,
    String? Function(String?)? validator,
    bool readOnly = false,
    String? helperText,
  }) {
    return TextFormField(
      controller: controller,
      keyboardType: keyboardType,
      validator: validator,
      readOnly: readOnly,
      style: TextStyle(
        color: readOnly ? AppColors.textSecondary : AppColors.textPrimary,
      ),
      decoration: InputDecoration(
        labelText: label,
        helperText: helperText,
        helperMaxLines: 2,
        suffixIcon: readOnly
            ? Icon(Iconsax.lock_1, size: 18, color: AppColors.textSecondary)
            : null,
        prefixIcon: Icon(icon, color: AppColors.primary),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: AppColors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: AppColors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: AppColors.primary, width: 2),
        ),
        filled: true,
        fillColor: AppColors.surface,
      ),
    );
  }

  Widget _buildDropdownField({
    required String label,
    required IconData icon,
    required String? value,
    required List<String> items,
    required void Function(String?) onChanged,
  }) {
    return DropdownButtonFormField<String>(
      initialValue: value,

      decoration: InputDecoration(
        labelText: label,
        labelStyle: TextStyle(color: AppColors.textSecondary),
        prefixIcon: Icon(icon, color: AppColors.primary),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: AppColors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: AppColors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: AppColors.primary, width: 2),
        ),
        filled: true,
        fillColor: AppColors.surface,
      ),
      items: items.map((String item) {
        return DropdownMenuItem<String>(value: item, child: Text(item));
      }).toList(),
      onChanged: onChanged,
    );
  }
}

/// What the profile page hands to the edit page through the router (`extra`).
class EditProfileArgs {
  const EditProfileArgs({required this.data, this.photoPath});

  final Map<String, dynamic> data;

  /// The photo on the phone now, shown until a new one is picked.
  final String? photoPath;
}
