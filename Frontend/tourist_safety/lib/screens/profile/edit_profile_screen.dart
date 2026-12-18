// lib/screens/profile/edit_profile_screen.dart

import 'package:tourist_safety/utils/validators.dart';
import 'dart:async';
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
import 'package:tourist_safety/screens/profile/profile_cache.dart';
import 'package:tourist_safety/screens/profile/profile_header.dart';
import 'package:tourist_safety/core/photos/photo_editor.dart';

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

  /// Crop, turn or brighten the new photo again before saving.
  Future<void> _editPhoto() async {
    Navigator.of(context).pop();
    final current = _newProfilePhoto;
    if (current == null) return;
    final edited = await PhotoEditor.edit(context, current.path);
    if (edited == null || !mounted) return;
    setState(() => _newProfilePhoto = File(edited));
  }

  Future<void> _pickImage(ImageSource source) async {
    Navigator.of(
      context,
    ).pop(); // close the source sheet first (cancelling the picker used to leave it open)
    final image = await PhotoEditor.pick(context, source, imageQuality: 80, maxWidth: 1024, camera: CameraDevice.front);
    if (image == null || !mounted) return;
    setState(() {
      _newProfilePhoto = File(image);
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
              'Change profile photo',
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
                if (_newProfilePhoto != null)
                  _buildImageSourceOption(
                    icon: Iconsax.crop,
                    label: 'Edit',
                    onTap: _editPhoto,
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

  /// What the save button says while it works ("Uploading photo"), null when idle.
  String? _stage;

  /// Saving waits only for what the user must not lose: the new photo reaching the server. Then the
  /// change shows at once on this phone, the page closes, and a message says when the server has it all.
  /// Text changes go through the offline queue, so they are kept even with no internet.
  Future<void> _saveProfile() async {
    if (!_formKey.currentState!.validate() || _isSaving) return;
    FocusScope.of(context).unfocus();
    final messenger = ScaffoldMessenger.of(context);

    final updates = <String, dynamic>{};
    if (_nameController.text.trim() != (widget.currentData['name'] ?? '')) {
      updates['name'] = _nameController.text.trim();
    }
    if (!_signInEmailSet && _emailController.text.trim() != (widget.currentData['email'] ?? '')) {
      updates['email'] = _emailController.text.trim();
    }
    if (_nationalityController.text.trim() != (widget.currentData['nationality'] ?? '')) {
      updates['nationality'] = _nationalityController.text.trim();
    }
    if (_selectedGender != widget.currentData['gender']) {
      updates['gender'] = _selectedGender;
    }
    final photo = _photoChanged ? _newProfilePhoto : null;
    if (updates.isEmpty && photo == null) {
      Navigator.pop(context, false);
      return;
    }

    setState(() {
      _isSaving = true;
      _stage = photo != null ? 'Uploading photo' : 'Saving';
    });
    String? id;
    try {
      id = (await _dbService.getUserProfile())?.id;
      if (photo != null) {
        final response = await _apiService.uploadProfilePhoto(photo).timeout(const Duration(seconds: 60));
        if (response['success'] != true) throw Exception('The server did not take the photo.');
        // Shown at once from the file the user picked: no waiting to download it back.
        if (id != null) {
          final path = await _photoService.adoptLocal(id, photo);
          MeLook.update(photoPath: path);
          unawaited(PersonPhotos.instance.invalidate(id));
        }
      }
      if (updates.isNotEmpty) {
        await PendingOps.instance.enqueue('profile.update', payload: updates, merge: true);
        await ProfileCache.write({...widget.currentData, ...updates});
        MeLook.update(name: updates['name'] as String?);
        DatabaseService.profileChanges.value++;
      }
    } on TimeoutException {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _stage = null;
        });
        _showSnackBar('The photo is taking too long to upload. Check your connection and try again.', isError: true);
      }
      return;
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _stage = null;
        });
        _showSnackBar(AppFeedback.friendly(e, fallback: 'Could not save. Try again.'), isError: true);
      }
      return;
    }
    if (mounted) Navigator.pop(context, true);
    unawaited(_confirm(messenger, hasUpdates: updates.isNotEmpty, photoFor: photo != null ? id : null));
  }

  /// After the page has closed: waits for the server and says how it went.
  static Future<void> _confirm(ScaffoldMessengerState messenger, {required bool hasUpdates, String? photoFor}) async {
    final api = ApiService();
    var delivered = true;
    try {
      if (hasUpdates) {
        await PendingOps.instance.flush().timeout(const Duration(seconds: 20));
        delivered = (await PendingOps.instance.keysOf(['profile.update'])).isEmpty;
      }
      if (delivered) {
        await api.syncUserDataFromServer().timeout(const Duration(seconds: 20));
        if (photoFor != null) {
          await ProfilePhotoService().fetchAndCacheProfilePhoto(photoFor, forceRefresh: true).timeout(const Duration(seconds: 20));
        }
        DatabaseService.profileChanges.value++;
      }
    } catch (e) {
      debugPrint('[edit-profile] confirm: $e');
      delivered = !hasUpdates || (await PendingOps.instance.keysOf(['profile.update'])).isEmpty;
    }
    AppFeedback.showOn(
      messenger,
      delivered ? 'Profile saved' : 'Saved on this phone. It reaches the server when you are back online.',
      kind: delivered ? FeedbackKind.success : FeedbackKind.info,
    );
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
              label: 'Full name',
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
              label: 'Email address',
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
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  child: _isSaving
                      ? Row(
                          key: const ValueKey('saving'),
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(color: AppColors.onPrimary, strokeWidth: 2),
                            ),
                            const SizedBox(width: 12),
                            Text(_stage ?? 'Saving', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                          ],
                        )
                      : const Text(
                          'Save changes',
                          key: ValueKey('idle'),
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                        ),
                ),
              ),
            ),

            const SizedBox(height: 16),

            // Cancel Button
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: _isSaving ? null : () => Navigator.pop(context),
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
