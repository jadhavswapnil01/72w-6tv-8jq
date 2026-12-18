// lib/screens/auth/registration_final_screen.dart  (FULL REPLACEMENT)
//
// Fixes (S5 + C-REG + C-SEC):
//  * phone is E.164 end-to-end (no hard-coded +91); the email is verified with a mailed code (spec §5.16)
//  * pre-flight: photo / documents are re-checked BEFORE the account is created
//  * the medical-upload dialog is AWAITED; no more Navigator.pop() of the registration route on error
//  * uploads happen only after the account exists, failures are reported and retryable, never silent
//  * picked files live in app storage (DraftFileStore), not the purgeable image_picker cache
//  * busy state is reported to the flow so Back is blocked while the account is being created
//  * consent choices are shown back to the user and recorded locally with a version + timestamp

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:tourist_safety/app/routes.dart';
import 'package:tourist_safety/features/privacy/consent_copy.dart';
import 'package:tourist_safety/models/user_model.dart';
import 'package:tourist_safety/screens/auth/registration_chrome.dart';
import 'package:tourist_safety/services/api_service.dart';
import 'package:tourist_safety/services/database_service.dart';
import 'package:tourist_safety/services/draft_file_store.dart';
import 'package:tourist_safety/services/firebase_service.dart';
import 'package:tourist_safety/utils/app_colors.dart';
import 'package:tourist_safety/utils/app_config.dart';
import 'package:tourist_safety/utils/app_snack.dart';
import 'package:tourist_safety/utils/phone_utils.dart';
import 'package:tourist_safety/utils/validators.dart';
import 'package:iconsax/iconsax.dart';
import 'package:tourist_safety/widgets/code_input.dart';
import 'package:tourist_safety/widgets/medical_upload_progress_dialog.dart';

class RegistrationFinalScreen extends StatefulWidget {
  final UserModel userModel;
  final List<Map<String, dynamic>> emergencyContacts;
  final List<String> medicalConditions;
  final List<Map<String, dynamic>> itineraryDestinations;
  final Map<String, bool> consent;
  final VoidCallback onRegistrationComplete;
  final List<Map<String, dynamic>> medicalDocuments;

  /// Jump back to step 1 (used when the phone number or photo needs to be entered again).
  final VoidCallback? onGoToStart;

  /// Reports "account creation in progress" so the flow can block Back.
  final ValueChanged<bool>? onBusyChanged;

  const RegistrationFinalScreen({
    Key? key,
    required this.userModel,
    required this.emergencyContacts,
    required this.medicalConditions,
    required this.itineraryDestinations,
    required this.consent,
    required this.medicalDocuments,
    required this.onRegistrationComplete,
    this.onGoToStart,
    this.onBusyChanged,
  }) : super(key: key);

  @override
  State<RegistrationFinalScreen> createState() =>
      _RegistrationFinalScreenState();
}

class _FollowUp {
  const _FollowUp({
    required this.photoMissing,
    required this.failedDocs,
    required this.skippedDocs,
  });
  final bool photoMissing;
  final int failedDocs;
  final int skippedDocs;
  bool get hasIssues => photoMissing || failedDocs > 0 || skippedDocs > 0;
}

class _RegistrationFinalScreenState extends State<RegistrationFinalScreen> {
  final _api = ApiService();
  final _db = DatabaseService();
  final _code = TextEditingController();

  bool _busy = false;
  bool _otpSent = false;
  String? _status;
  Timer? _resendTimer;
  int _resendIn = 0;

  static const _defaultConditions = [
    'Diabetes',
    'Heart Condition',
    'Asthma',
    'Allergies',
    'Epilepsy',
    'Hypertension',
  ];

  @override
  void dispose() {
    _resendTimer?.cancel();
    _code.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- state helpers

  void _setBusy(bool value, {String? status}) {
    if (!mounted) return;
    setState(() {
      _busy = value;
      _status = value ? status : null;
    });
    widget.onBusyChanged?.call(value);
  }

  void _setStatus(String status) {
    if (mounted) setState(() => _status = status);
  }

  void _startResendTimer() {
    _resendTimer?.cancel();
    setState(() => _resendIn = AppConfig.otpResendSeconds);
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() => _resendIn -= 1);
      if (_resendIn <= 0) t.cancel();
    });
  }

  // ---------------------------------------------------------------- OTP

  String get _email => (widget.userModel.email ?? '').trim();

  /// Before a code is sent: send it. After: register with the code.
  Future<void> _onPrimary() async {
    if (_busy) return;
    if (!_otpSent) {
      await _sendCode();
      return;
    }
    final code = _code.text.trim();
    if (code.length != AppConfig.otpLength) {
      AppSnack.show(
        context,
        'Enter all ${AppConfig.otpLength} digits of the code.',
        isError: true,
      );
      return;
    }
    await _register(otp: code);
  }

  Future<void> _sendCode() async {
    if (Validators.validateEmail(_email) != null) {
      AppSnack.show(
        context,
        'Your email is missing or invalid. Please enter it again.',
        isError: true,
      );
      widget.onGoToStart?.call();
      return;
    }
    // The photo is required; catch a missing one before the user waits for a mail.
    if (await DraftFileStore.resolve(widget.userModel.profileImagePath) ==
        null) {
      await _showMissingPhotoDialog();
      return;
    }

    _setBusy(true, status: 'Sending a code to $_email…');
    try {
      await _api.sendOTP(email: _email, purpose: 'REGISTRATION');
      if (!mounted) return;
      setState(() {
        _otpSent = true;
        _code.clear();
      });
      _startResendTimer();
      AppSnack.show(context, 'Code sent to $_email');
    } on ApiException catch (e) {
      _handleApiError(e);
    } catch (_) {
      if (mounted) {
        AppSnack.show(
          context,
          'Could not send the code. Check your connection and try again.',
          isError: true,
        );
      }
    } finally {
      _setBusy(false);
    }
  }

  void _phoneProblem() {
    AppSnack.show(
      context,
      'Your phone number is missing or invalid. Please enter it again.',
      isError: true,
    );
    widget.onGoToStart?.call();
  }

  /// The server's sentence, with the way out where there is one: an email that already has an
  /// account can sign in, a number on another account can be changed.
  void _handleApiError(ApiException e) {
    if (!mounted) return;
    SnackBarAction? action;
    if (e.statusCode == 409 && e.message.toLowerCase().contains('email')) {
      action = SnackBarAction(
        label: 'Sign in',
        textColor: Colors.white,
        onPressed: () => context.go(Routes.login),
      );
    } else if (e.statusCode == 409) {
      action = SnackBarAction(
        label: 'Change number',
        textColor: Colors.white,
        onPressed: () => widget.onGoToStart?.call(),
      );
    } else if (_otpSent && (e.statusCode == 400 || e.statusCode == 429)) {
      _code
          .clear(); // wrong, expired or used up: the next try starts from an empty field
    }
    AppSnack.show(
      context,
      e.message,
      isError: true,
      action: action,
      duration: action == null ? null : const Duration(seconds: 6),
    );
  }

  // ---------------------------------------------------------------- registration

  Future<void> _register({required String otp}) async {
    _setBusy(true, status: 'Checking your details…');
    var registered = false;
    _FollowUp? followUp;

    try {
      // ---- pre-flight (nothing has been created on the server yet) ----
      final phone = PhoneUtils.tryParse(widget.userModel.phoneNumber);
      if (phone == null || !phone.isValid()) {
        _phoneProblem();
        return;
      }
      final e164 = PhoneUtils.toE164(phone);
      widget.userModel.phoneNumber = e164;

      final photo = await DraftFileStore.resolve(
        widget.userModel.profileImagePath,
      );
      if (photo == null) {
        await _showMissingPhotoDialog();
        return;
      }
      final docCheck = await _resolveMedicalDocuments();

      // ---- create the account ----
      _setStatus('Creating your account…');
      String? fcmToken;
      try {
        fcmToken = await FirebaseService().getFreshToken();
      } catch (e) {
        debugPrint('[register] FCM token unavailable: $e');
      }

      final contactsPayload = widget.emergencyContacts
          .map(
            (c) => {
              'name': c['name'],
              'phone': c['phone_number'],
              'relationship': c['relationship'],
            },
          )
          .toList();

      final itineraryPayload = widget.itineraryDestinations
          .map(
            (d) => {
              'id': d['id'] ?? 'temp_${DateTime.now().millisecondsSinceEpoch}',
              'name': d['name'],
              'latitude': d['latitude'],
              'longitude': d['longitude'],
              'city': d['city'],
              'place_id': d['place_id'],
              'date_range_start': d['date_range_start'],
              'date_range_end': d['date_range_end'],
              'is_ai_suggestion': d['is_ai_suggestion'] ?? false,
            },
          )
          .toList();

      widget.userModel.fullName = Validators.cleanName(
        widget.userModel.fullName,
      );
      final draftId = widget
          .userModel
          .id; // register() overwrites id with the real tourist id

      final response = await _api.register(
        email: _email,
        otp: otp,
        mobileNumber: e164,
        userData: widget.userModel,
        fcmToken: fcmToken,
        emergencyContacts: contactsPayload,
        medicalConditions: widget.medicalConditions,
        itinerary: {'destinations': itineraryPayload},
        consent: widget.consent,
      );
      if (response['success'] != true) {
        throw ApiException('Registration failed. Please try again.', 400);
      }
      registered =
          true; // from here on the account EXISTS: nothing below may block the user

      followUp = await _afterRegistration(
        draftId: draftId,
        photo: photo,
        docs: docCheck.docs,
        skippedDocs: docCheck.missing,
      );
    } on ApiException catch (e) {
      if (!registered) _handleApiError(e);
    } catch (e) {
      debugPrint('[register] unexpected error (registered=$registered): $e');
      if (!registered && mounted) {
        AppSnack.show(
          context,
          'Registration failed. Check your connection and try again.',
          isError: true,
        );
      }
    } finally {
      _setBusy(false);
    }

    if (!registered || !mounted) return;
    if (followUp != null && followUp.hasIssues)
      await _showFollowUpDialog(followUp);
    if (mounted) widget.onRegistrationComplete();
  }

  /// Never throws: every step is isolated so a local-DB or upload problem cannot strand a user
  /// whose account was already created.
  Future<_FollowUp> _afterRegistration({
    required String? draftId,
    required File photo,
    required List<Map<String, dynamic>> docs,
    required int skippedDocs,
  }) async {
    await _persistLocally(draftId: draftId);

    var photoUploaded = false;
    try {
      photoUploaded = await _uploadPhotoWithRetry(photo);
    } catch (e) {
      debugPrint('[register] photo upload step failed: $e');
    }

    var failedDocs = <Map<String, dynamic>>[];
    try {
      failedDocs = await _runMedicalUploads(docs);
    } catch (e) {
      debugPrint('[register] medical upload step failed: $e');
      failedDocs = docs;
    }

    await DraftFileStore.clearAll(); // do not leave medical records / photos in app storage

    return _FollowUp(
      photoMissing: !photoUploaded,
      failedDocs: failedDocs.length,
      skippedDocs: skippedDocs,
    );
  }

  Future<void> _persistLocally({required String? draftId}) async {
    try {
      final userId = widget.userModel.id;
      if (userId == null) return;
      widget.userModel.isVerified = true;
      await _db.saveUserProfile(widget.userModel);

      for (final c in widget.emergencyContacts) {
        await _db.saveEmergencyContact(
          userId: userId,
          name: c['name'],
          phoneNumber: c['phone_number'],
          relationship: c['relationship'],
          priority: c['priority'] ?? 1,
        );
      }
      for (final condition in widget.medicalConditions) {
        await _db.saveMedicalCondition(
          userId: userId,
          conditionName: condition,
          isCustom: !_defaultConditions.contains(condition),
        );
      }
      for (var i = 0; i < widget.itineraryDestinations.length; i++) {
        final d = widget.itineraryDestinations[i];
        await _db.saveDestination(
          id: d['id'] ?? 'dest_$i',
          userId: userId,
          name: d['name'],
          latitude: d['latitude']?.toDouble() ?? 0.0,
          longitude: d['longitude']?.toDouble() ?? 0.0,
          dateRangeStart: d['date_range_start'],
          dateRangeEnd: d['date_range_end'],
          city: d['city'],
          placeId: d['place_id'],
          isAiSuggestion: d['is_ai_suggestion'] ?? false,
          orderIndex: i,
        );
      }

      // Registration drafts were stored under a temporary id: remove the orphans.
      if (draftId != null && draftId != userId)
        await _db.clearDestinations(draftId);

      // Record what the person agreed to, and which wording they saw.
      await _db.saveSetting('consent_json', jsonEncode(widget.consent));
      await _db.saveSetting('consent_version', ConsentCopy.version);
      await _db.saveSetting(
        'consent_at',
        DateTime.now().toUtc().toIso8601String(),
      );
    } catch (e) {
      // Not fatal: syncUserDataFromServer() at next login rebuilds the local copy.
      debugPrint('[register] local persistence failed: $e');
    }
  }

  // ---------------------------------------------------------------- uploads

  Future<({List<Map<String, dynamic>> docs, int missing})>
  _resolveMedicalDocuments() async {
    final usable = <Map<String, dynamic>>[];
    var missing = 0;
    for (final doc in widget.medicalDocuments) {
      final file = await DraftFileStore.resolve(doc['file_path'] as String?);
      if (file == null) {
        missing++;
      } else {
        usable.add({...doc, 'file_path': file.path});
      }
    }
    return (docs: usable, missing: missing);
  }

  Future<bool> _uploadPhotoWithRetry(File photo) async {
    while (true) {
      try {
        _setStatus('Uploading your profile photo…');
        await _api
            .uploadProfilePhoto(photo)
            .timeout(const Duration(seconds: 60));
        return true;
      } catch (e) {
        debugPrint('[register] profile photo upload failed: $e');
        if (!mounted) return false;
        if (!await _askRetryPhoto()) return false;
      }
    }
  }

  /// Returns the documents that did NOT upload. Awaits the dialog (the old code did not).
  Future<List<Map<String, dynamic>>> _runMedicalUploads(
    List<Map<String, dynamic>> docs,
  ) async {
    if (docs.isEmpty || !mounted) return const [];
    final token = await _db.getValidAuthToken();
    if (token == null)
      return docs; // nothing can be uploaded; reported to the user afterwards
    if (!mounted) return docs;

    final failed = await showDialog<List<Map<String, dynamic>>>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: MedicalUploadProgressDialog(documents: docs, token: token),
      ),
    );
    // null should not happen; if it does, assume failure so the person is told to double-check.
    return failed ?? docs;
  }

  // ---------------------------------------------------------------- dialogs

  Future<bool> _askRetryPhoto() async {
    final retry = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Profile photo not uploaded'),
        content: const Text(
          'Your account is created, but the photo could not be uploaded. Responders use it to '
          'identify you, so it is worth another try.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Skip for now'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Try again'),
          ),
        ],
      ),
    );
    return retry ?? false;
  }

  Future<void> _showMissingPhotoDialog() async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Profile photo needed'),
        content: const Text(
          'Your phone removed the photo you picked while the app was in the background. '
          'Please choose it again.',
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              widget.onGoToStart?.call();
            },
            child: const Text('Go to step 1'),
          ),
        ],
      ),
    );
  }

  Future<void> _showFollowUpDialog(_FollowUp f) async {
    final lines = <String>[
      if (f.photoMissing)
        '• Your profile photo was not uploaded. Add it from your Profile.',
      if (f.failedDocs > 0)
        '• ${f.failedDocs} medical document(s) could not be uploaded. Add them again under Medical Records.',
      if (f.skippedDocs > 0)
        '• ${f.skippedDocs} medical document(s) were no longer available on your phone and were skipped.',
    ];
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Account created'),
        content: Text(
          'A few things still need your attention:\n\n${lines.join('\n')}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Got it'),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) {
    final phoneText = PhoneUtils.display(widget.userModel.phoneNumber);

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
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 4),
                        Text(
                          'Almost done',
                          style: TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.bold,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          _otpSent
                              ? 'Enter the 6-digit code we sent to $_email.'
                              : "Review your details. We'll email a code to $_email to confirm it's yours.",
                          style: TextStyle(
                            fontSize: 14,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 28),
                        _summaryCard(phoneText),
                        const SizedBox(height: 20),
                        _consentSummary(),
                        const SizedBox(height: 28),
                        if (_otpSent) ...[
                          CodeInput(
                            length: AppConfig.otpLength,
                            controller: _code,
                            enabled: !_busy,
                            onCompleted: (_) => _onPrimary(),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              TextButton.icon(
                                onPressed: _busy ? null : widget.onGoToStart,
                                icon: const Icon(Iconsax.edit_2, size: 16),
                                label: const Text('Change email'),
                              ),
                              const Spacer(),
                              TextButton(
                                onPressed: (_busy || _resendIn > 0)
                                    ? null
                                    : _sendCode,
                                child: Text(
                                  _resendIn > 0
                                      ? 'Resend in ${_resendIn}s'
                                      : 'Resend code',
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: RegistrationHeader(step: RegistrationSteps.finish),
                ),
              ],
            ),
          ),
          RegistrationAction(
            label: _otpSent ? 'Create account' : 'Email me a code',
            onPressed: _onPrimary,
            busy: _busy,
            note: _status,
          ),
        ],
      ),
    );
  }

  Widget _summaryCard(String phoneText) {
    final cities = [
      for (final d in widget.itineraryDestinations)
        if (d['is_ai_suggestion'] != true) '${d['city'] ?? d['name']}',
    ];
    final sights = widget.itineraryDestinations.length - cities.length;
    final tripText = cities.isEmpty
        ? 'Exploring, no fixed plan'
        : '${cities.take(3).join(', ')}${cities.length > 3 ? ' +${cities.length - 3}' : ''}'
              '${sights > 0 ? ', $sights sight${sights == 1 ? '' : 's'}' : ''}';
    final contacts = widget.emergencyContacts.length;
    final conds = widget.medicalConditions.length;
    final docs = widget.medicalDocuments.length;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: AppColors.primary.withValues(alpha: 0.15),
          width: 2,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Review your information',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 16),
          _summaryRow(
            'Full name',
            widget.userModel.fullName ?? 'Not provided',
            Icons.person_outline,
          ),
          _summaryRow('Mobile number', phoneText, Icons.phone_android_outlined),
          _summaryRow(
            'Email',
            widget.userModel.email ?? 'Not provided',
            Icons.email_outlined,
          ),
          _summaryRow('Your trip', tripText, Icons.place_outlined),
          _summaryRow(
            'Emergency contacts',
            '$contacts contact${contacts == 1 ? '' : 's'} added',
            Icons.emergency_outlined,
          ),
          _summaryRow(
            'Medical conditions',
            conds == 0
                ? 'None declared'
                : '$conds condition${conds == 1 ? '' : 's'}',
            Icons.medical_services_outlined,
          ),
          _summaryRow(
            'Medical documents',
            docs == 0 ? 'None' : '$docs document${docs == 1 ? '' : 's'}',
            Icons.description_outlined,
          ),
        ],
      ),
    );
  }

  Widget _consentSummary() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Your privacy choices',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 12),
          for (final item in ConsentCopy.items)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    (widget.consent[item.key] ?? false)
                        ? Icons.check_circle
                        : Icons.cancel_outlined,
                    size: 20,
                    color: (widget.consent[item.key] ?? false)
                        ? AppColors.success
                        : AppColors.textHint,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '${item.title}: ${(widget.consent[item.key] ?? false) ? 'On' : 'Off'}',
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 14,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 4),
          Text(
            'You can change any of these at any time in Settings › Privacy & data.',
            style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
          ),
        ],
      ),
    );
  }

  Widget _summaryRow(String label, String value, IconData icon) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.background.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, size: 20, color: AppColors.primary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  value,
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
