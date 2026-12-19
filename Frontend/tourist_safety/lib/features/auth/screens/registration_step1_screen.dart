// C:\Users\swapn\CPP Dev\dtid-local\Frontend\tourist_safety\lib\features\auth\screens\registration_step1_screen.dart

import 'dart:async';
import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';
import 'package:tourist_safety/models/user_model.dart';
import 'package:go_router/go_router.dart';
import 'package:tourist_safety/app/routes.dart';
import 'package:tourist_safety/screens/auth/registration_chrome.dart';
import 'package:tourist_safety/services/api_service.dart';
import 'package:tourist_safety/services/draft_file_store.dart';
import 'package:tourist_safety/utils/app_snack.dart';
import 'package:tourist_safety/utils/validators.dart';
import 'package:iconsax/iconsax.dart';
import 'package:tourist_safety/widgets/custom_text_field.dart';
import 'package:tourist_safety/widgets/phone_input_field.dart';
import 'package:tourist_safety/utils/app_colors.dart';
import 'package:tourist_safety/core/photos/photo_editor.dart';

class RegistrationStep1Screen extends StatefulWidget {
  final UserModel userModel;
  final VoidCallback onNext;

  const RegistrationStep1Screen({
    Key? key,
    required this.userModel,
    required this.onNext,
  }) : super(key: key);

  @override
  State<RegistrationStep1Screen> createState() =>
      _RegistrationStep1ScreenState();
}

class _RegistrationStep1ScreenState extends State<RegistrationStep1Screen>
    with TickerProviderStateMixin {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _phone = PhoneFieldController();

  File? _selectedImage;
  bool _isLoading = false;

  // What the server said is already taken, so the field shows it until the user changes it.
  String? _takenEmail;
  String? _takenPhone;
  bool _showAdditionalFields = false;

  // New state variable to control the image prompt
  bool _showImagePrompt = false;

  late AnimationController _animationController;
  late Animation<Offset> _slideAnimation;

  String? _selectedGender;
  String? _selectedAgeGroup;
  String? _selectedTourType;
  String? _selectedNationality;

  final List<String> _genders = [
    'Male',
    'Female',
    'Other',
    'Prefer not to say',
  ];
  final List<String> _ageGroups = [
    '18-25',
    '26-35',
    '36-45',
    '46-55',
    '56-65',
    '65+',
  ];
  final List<String> _tourTypes = ['Individual', 'Family', 'Tour Operator'];
  final List<String> _nationalities = [
    'Indian',
    'American',
    'British',
    'Canadian',
    'Australian',
    'German',
    'French',
    'Japanese',
    'Chinese',
    'Other',
  ];

  @override
  void initState() {
    super.initState();
    _nameController.text = widget.userModel.fullName ?? '';
    _emailController.text = widget.userModel.email ?? '';
    _phone.setE164(widget.userModel.phoneNumber);

    _selectedGender = widget.userModel.gender;
    _selectedAgeGroup = widget.userModel.ageGroup;
    _selectedTourType = widget.userModel.tourType;
    _selectedNationality = widget.userModel.nationality;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkBasicFieldsCompletion();
    });

    _animationController = AnimationController(
      duration: const Duration(milliseconds: 500),
      vsync: this,
    );

    _slideAnimation =
        Tween<Offset>(
          begin: const Offset(0.0, 0.5), // Start from slightly below
          end: Offset.zero,
        ).animate(
          CurvedAnimation(
            parent: _animationController,
            curve: Curves.easeOutCubic,
          ),
        );

    _nameController.addListener(_checkBasicFieldsCompletion);
    _emailController.addListener(_checkBasicFieldsCompletion);
    _phone.addListener(_checkBasicFieldsCompletion);
    _restorePhoto();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _phone.dispose();
    _animationController.dispose();
    super.dispose();
  }

  void _checkBasicFieldsCompletion() {
    // Check if only the text fields are valid
    final areTextFieldsValid =
        Validators.validateName(_nameController.text) == null &&
        Validators.validateEmail(_emailController.text) == null &&
        _phone.validate() == null;

    // --- NEW LOGIC FOR IMAGE PROMPT ---
    // Show the prompt if text fields are fine but image is missing
    if (areTextFieldsValid && _selectedImage == null) {
      if (!_showImagePrompt) {
        setState(() => _showImagePrompt = true);
      }
    } else {
      if (_showImagePrompt) {
        setState(() => _showImagePrompt = false);
      }
    }

    // Check if the whole basic section (text fields + image) is complete
    final isBasicSectionComplete = areTextFieldsValid && _selectedImage != null;

    if (isBasicSectionComplete && !_showAdditionalFields) {
      setState(() => _showAdditionalFields = true);
      _animationController.forward();
    } else if (!isBasicSectionComplete && _showAdditionalFields) {
      _animationController.reverse().then((_) {
        if (mounted) setState(() => _showAdditionalFields = false);
      });
    }

    // Always update button state
    setState(() {});
  }

  /// Picked files come from the OS cache, which can be purged before the last registration
  /// step. Copy into app storage immediately.
  /// Crop, turn or brighten the chosen photo again.
  Future<void> _editImage() async {
    Navigator.of(context).pop(); // close the bottom sheet
    final current = _selectedImage;
    if (current == null) return;
    final edited = await PhotoEditor.edit(context, current.path);
    if (edited == null || !mounted) return;
    final saved = await DraftFileStore.persist(edited, prefix: 'profile');
    if (!mounted) return;
    setState(() => _selectedImage = saved);
    if (current.path != saved.path) unawaited(DraftFileStore.deleteOne(current.path));
  }

  Future<void> _pickImage(ImageSource source) async {
    Navigator.of(context).pop(); // close the bottom sheet
    try {
      final picked = await PhotoEditor.pick(
        context,
        source,
        imageQuality: 80,
        maxWidth: 1600,
        camera: CameraDevice.front,
      );
      if (picked == null || !mounted) return;

      final saved = await DraftFileStore.persist(
        picked,
        prefix: 'profile',
      );
      if (!mounted) return;
      final old = _selectedImage;
      setState(() => _selectedImage = saved);
      if (old != null && old.path != saved.path) {
        unawaited(DraftFileStore.deleteOne(old.path));
      }
      _checkBasicFieldsCompletion();
    } catch (_) {
      if (mounted) {
        AppSnack.show(
          context,
          'Could not get that photo. Please try again.',
          isError: true,
        );
      }
    }
  }

  Future<void> _restorePhoto() async {
    final file = await DraftFileStore.resolve(
      widget.userModel.profileImagePath,
    );
    if (file == null || !mounted) return;
    setState(() => _selectedImage = file);
    _checkBasicFieldsCompletion();
  }

  bool _areAllTextFieldsValid() {
    return Validators.validateName(_nameController.text) == null &&
        Validators.validateEmail(_emailController.text) == null &&
        _phone.validate() == null;
  }

  bool _isFormComplete() {
    if (!_areAllTextFieldsValid() || _selectedImage == null) return false;

    if (_showAdditionalFields) {
      return _selectedGender != null &&
          _selectedAgeGroup != null &&
          _selectedTourType != null &&
          _selectedNationality != null;
    }
    return true;
  }

  String? _emailError(String? value) {
    final format = Validators.validateEmail(value);
    if (format != null) return format;
    if (_takenEmail != null && value!.trim().toLowerCase() == _takenEmail) {
      return 'An account already uses this email. Sign in instead.';
    }
    return null;
  }

  String? _phoneTakenError() =>
      _takenPhone != null && _phone.e164 == _takenPhone
      ? 'This number is already on another account.'
      : null;

  /// Asks the server whether the email or the number belongs to an account already, before the
  /// user fills in the rest (spec §5.16). True when both are free.
  Future<bool> _detailsAreFree() async {
    final email = _emailController.text.trim();
    final phone = _phone.e164!;
    try {
      final r = await ApiService().checkAvailable(
        email: email,
        mobileNumber: phone,
      );
      if (!mounted) return false;
      setState(() {
        _takenEmail = r.emailTaken ? email.toLowerCase() : null;
        _takenPhone = r.phoneTaken ? phone : null;
      });
      if (!r.emailTaken && !r.phoneTaken) return true;
      _formKey.currentState?.validate();
      if (r.emailTaken) {
        AppSnack.show(
          context,
          'An account already uses this email.',
          isError: true,
          action: SnackBarAction(
            label: 'Sign in',
            textColor: Colors.white,
            onPressed: () => context.go(Routes.login),
          ),
        );
      }
      return false;
    } on ApiException catch (e) {
      if (mounted) AppSnack.show(context, e.message, isError: true);
    } catch (_) {
      if (mounted) {
        AppSnack.show(
          context,
          "Couldn't check your details. Check your connection and try again.",
          isError: true,
        );
      }
    }
    return false;
  }

  Future<void> _handleNext() async {
    if (_isLoading) return;
    if (_formKey.currentState?.validate() == false) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please correct the errors in the form.')),
      );
      return;
    }

    if (!_isFormComplete()) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please complete all fields to continue.'),
        ),
      );
      return;
    }

    setState(() => _isLoading = true);
    final free = await _detailsAreFree();
    if (mounted) setState(() => _isLoading = false);
    if (!free || !mounted) return;

    // Saved locally; RegistrationFinalScreen uploads it once the email is verified.
    widget.userModel.fullName = Validators.cleanName(_nameController.text);
    widget.userModel.email = _emailController.text.trim();
    widget.userModel.phoneNumber = _phone.e164;
    widget.userModel.profileImagePath = _selectedImage?.path;
    widget.userModel.gender = _selectedGender;
    widget.userModel.ageGroup = _selectedAgeGroup;
    widget.userModel.tourType = _selectedTourType;
    widget.userModel.nationality = _selectedNationality;

    widget.onNext();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          Expanded(
            child: Stack(
              children: [
                SingleChildScrollView(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      24.0,
                      RegistrationHeader.inset(context),
                      24.0,
                      24.0,
                    ),
                    child: Form(
                      key: _formKey,
                      child: Column(
                        children: [
                          const SizedBox(height: 8.0),
                          _buildPhotoUploadWidget(),
                          const SizedBox(height: 24.0),
                          CustomTextField(
                            controller: _nameController,
                            hintText: 'Full name',
                            prefixIcon: Iconsax.user,
                            keyboardType: TextInputType.name,
                            textCapitalization: TextCapitalization.words,
                            autofillHints: const [AutofillHints.name],
                            textInputAction: TextInputAction.next,
                            validator: Validators.validateName,
                          ),
                          CustomTextField(
                            controller: _emailController,
                            hintText: 'Email (you sign in with it)',
                            prefixIcon: Iconsax.sms,
                            keyboardType: TextInputType.emailAddress,
                            autofillHints: const [AutofillHints.email],
                            textInputAction: TextInputAction.next,
                            validator: _emailError,
                          ),
                          PhoneInputField(
                            controller: _phone,
                            extraValidator: _phoneTakenError,
                          ),

                          _buildImagePromptWidget(),

                          if (_showAdditionalFields)
                            FadeTransition(
                              opacity: _animationController,
                              child: SlideTransition(
                                position: _slideAnimation,
                                child: Column(
                                  children: [
                                    const SizedBox(height: 16.0),
                                    _buildDropdownField(
                                      hint: 'Gender',
                                      icon: Iconsax.user_tag,
                                      value: _selectedGender,
                                      items: _genders,
                                      onChanged: (value) {
                                        setState(() => _selectedGender = value);
                                        _checkBasicFieldsCompletion();
                                      },
                                    ),
                                    const SizedBox(height: 16.0),
                                    _buildDropdownField(
                                      hint: 'Age group',
                                      icon: Iconsax.cake,
                                      value: _selectedAgeGroup,
                                      items: _ageGroups,
                                      onChanged: (value) {
                                        setState(
                                          () => _selectedAgeGroup = value,
                                        );
                                        _checkBasicFieldsCompletion();
                                      },
                                    ),
                                    const SizedBox(height: 16.0),
                                    _buildDropdownField(
                                      hint: 'Travelling as',
                                      icon: Iconsax.people,
                                      value: _selectedTourType,
                                      items: _tourTypes,
                                      onChanged: (value) {
                                        setState(
                                          () => _selectedTourType = value,
                                        );
                                        _checkBasicFieldsCompletion();
                                      },
                                    ),
                                    const SizedBox(height: 16.0),
                                    _buildDropdownField(
                                      hint: 'Nationality',
                                      icon: Iconsax.flag,
                                      value: _selectedNationality,
                                      items: _nationalities,
                                      onChanged: (value) {
                                        setState(
                                          () => _selectedNationality = value,
                                        );
                                        _checkBasicFieldsCompletion();
                                      },
                                    ),
                                  ],
                                ),
                              ),
                            ),

                          const SizedBox(height: 24.0),
                        ],
                      ),
                    ),
                  ),
                ),
                const Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: RegistrationHeader(step: RegistrationSteps.personal),
                ),
              ],
            ),
          ),
          RegistrationAction(
            label: _isLoading ? 'Checking your details' : 'Next: your trip',
            onPressed: _handleNext,
            busy: _isLoading,
            enabled: _isFormComplete(),
          ),
        ],
      ),
    );
  }

  Widget _buildImagePromptWidget() {
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 400),
      opacity: _showImagePrompt ? 1.0 : 0.0,
      child: _showImagePrompt
          ? Container(
              margin: const EdgeInsets.only(top: 16.0),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: AppColors.primary.withValues(alpha: 0.3),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.arrow_upward,
                    color: Color.fromARGB(255, 213, 205, 43),
                    size: 20,
                  ),
                  SizedBox(width: 12),
                  Flexible(
                    child: Text(
                      "Add profile photo to continue!",
                      style: TextStyle(
                        color: AppColors.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            )
          : const SizedBox.shrink(),
    );
  }

  Widget _buildPhotoUploadWidget() {
    return Column(
      children: [
        GestureDetector(
          onTap: () => _showImageSourceDialog(),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 300),
            height: 120,
            width: 120,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: AppColors.background,
              border: Border.all(color: AppColors.primary, width: 2),
              boxShadow: [
                BoxShadow(
                  color: AppColors.primary.withValues(
                    alpha: _showImagePrompt ? 0.3 : 0.0,
                  ),
                  blurRadius: _showImagePrompt ? 12 : 0,
                  spreadRadius: _showImagePrompt ? 4 : 0,
                ),
              ],
            ),
            child: _selectedImage != null
                ? ClipOval(
                    child: Image.file(
                      _selectedImage!,
                      width: 120,
                      height: 120,
                      fit: BoxFit.cover,
                    ),
                  )
                : Icon(
                    Icons.camera_alt_outlined,
                    size: 48,
                    color: AppColors.primary.withValues(alpha: 0.8),
                  ),
          ),
        ),
        if (_selectedImage == null) ...[
          const SizedBox(height: 12),
          Text(
            'Tap to upload a photo',
            style: TextStyle(color: AppColors.textSecondary),
          ),
        ],
      ],
    );
  }

  Future<void> _showImageSourceDialog() {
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
              'Choose a profile photo',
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
                  icon: Icons.photo_library_outlined,
                  label: 'Gallery',
                  onTap: () => _pickImage(ImageSource.gallery),
                ),
                _buildImageSourceOption(
                  icon: Icons.camera_alt_outlined,
                  label: 'Camera',
                  onTap: () => _pickImage(ImageSource.camera),
                ),
                if (_selectedImage != null)
                  _buildImageSourceOption(
                    icon: Icons.crop_rotate,
                    label: 'Edit',
                    onTap: _editImage,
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
              color: AppColors.background,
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

  // --- UPDATED DROPDOWN WIDGET ---
  Widget _buildDropdownField({
    required String hint,
    required IconData icon,
    required String? value,
    required List<String> items,
    required ValueChanged<String?> onChanged,
  }) {
    return DropdownButtonFormField<String>(
      initialValue: value,
      isExpanded: true,
      // // Remove the default underline for a cleaner look
      // underline: const SizedBox(),
      decoration: InputDecoration(
        // Use hintText instead of labelText for a more minimalist feel
        hintText: hint,
        hintStyle: TextStyle(color: AppColors.textHint),
        prefixIcon: Icon(icon, color: AppColors.textSecondary),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12.0),
          borderSide: BorderSide.none,
        ),
        filled: true,
        fillColor: AppColors.surface,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16.0,
          vertical: 16.0,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: AppColors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: AppColors.primary, width: 2),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppColors.error),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppColors.error, width: 2),
        ),
      ),
      items: items.map((String item) {
        return DropdownMenuItem<String>(
          value: item,
          child: Text(item, style: TextStyle(color: AppColors.textPrimary)),
        );
      }).toList(),
      onChanged: (newValue) {
        onChanged(newValue);
        _checkBasicFieldsCompletion();
      },
      dropdownColor: AppColors.surface,
      // Add a border radius to the dropdown menu itself for consistency
      borderRadius: BorderRadius.circular(12),
      icon: Icon(Icons.keyboard_arrow_down, color: AppColors.textSecondary),
    );
  }
}
