// lib/screens/auth/login_screen.dart
//
// Email -> code -> signed in (spec §5.16). The email is the sign-in identity; the server mails a
// 6-digit code to it and always requires one. Errors show in place (spec §5.19), not as snackbars.

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:tourist_safety/app/auth_state.dart';
import 'package:tourist_safety/app/routes.dart';
import 'package:tourist_safety/services/api_service.dart';
import 'package:tourist_safety/services/firebase_service.dart';
import 'package:tourist_safety/services/profile_photo_service.dart';
import 'package:tourist_safety/services/tour_service.dart';
import 'package:iconsax/iconsax.dart';
import 'package:tourist_safety/app/theme/tokens.dart';
import 'package:tourist_safety/widgets/app_page.dart';
import 'package:tourist_safety/widgets/code_input.dart';
import 'package:tourist_safety/utils/app_config.dart';
import 'package:tourist_safety/utils/app_snack.dart';
import 'package:tourist_safety/utils/validators.dart';

enum _LoginStage { email, code }

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _api = ApiService();
  final _email = TextEditingController();
  final _code = TextEditingController();

  _LoginStage _stage = _LoginStage.email;
  bool _busy = false;
  String? _emailError; // shown under the email field
  bool _noAccount = false; // the email has no account: offer to make one
  String? _codeError; // shown under the code boxes
  Timer? _resendTimer;
  int _resendIn = 0;

  @override
  void dispose() {
    _resendTimer?.cancel();
    _email.dispose();
    _code.dispose();
    super.dispose();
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

  String get _address => _email.text.trim();

  Future<void> _onPrimary() async {
    if (_busy) return;
    if (_stage == _LoginStage.email) {
      if (!_formKey.currentState!.validate()) return;
      await _requestCode();
    } else {
      final code = _code.text.trim();
      if (code.length != AppConfig.otpLength) {
        setState(() => _codeError = 'Enter all ${AppConfig.otpLength} digits.');
        return;
      }
      await _login(otp: code);
    }
  }

  Future<void> _requestCode({bool resend = false}) async {
    setState(() {
      _busy = true;
      _emailError = null;
      _noAccount = false;
      _codeError = null;
    });
    try {
      await _api.sendOTP(email: _address, purpose: 'LOGIN');
      if (!mounted) return;
      setState(() {
        _stage = _LoginStage.code;
        _code.clear();
      });
      _startResendTimer();
      if (resend) AppSnack.show(context, 'New code sent to $_address');
    } on ApiException catch (e) {
      if (!mounted) return;
      // 400: no account uses this email. Offer the way to make one, in place.
      setState(() {
        _noAccount = e.statusCode == 400;
        if (_stage == _LoginStage.code) {
          _codeError = e.message;
        } else {
          _emailError = e.message;
        }
      });
    } catch (_) {
      if (mounted) {
        const msg = 'Could not send the code. Check your connection and try again.';
        setState(() => _stage == _LoginStage.code ? _codeError = msg : _emailError = msg);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _login({required String otp}) async {
    setState(() {
      _busy = true;
      _codeError = null;
    });
    try {
      String? fcmToken;
      try {
        fcmToken = await FirebaseService().getFreshToken();
      } catch (e) {
        debugPrint('Failed to get FCM token: $e');
      }

      final response = await _api.login(
        email: _address,
        otp: otp,
        fcmToken: fcmToken,
      );
      if (response['success'] != true) {
        throw ApiException('Sign-in failed. Please try again.', 400);
      }

      try {
        final touristId = response['token_id'];
        if (touristId != null) {
          unawaited(
            ProfilePhotoService()
                .fetchAndCacheProfilePhoto(touristId, forceRefresh: true)
                .catchError((Object _) => null),
          );
        }
      } catch (_) {}
      try {
        await _api.syncUserDataFromServer().timeout(
          const Duration(seconds: 6),
          onTimeout: () {},
        );
      } catch (e) {
        debugPrint('Data sync warning: $e');
      }

      if (!mounted) return;
      TourService.markFreshLogin();
      AuthState.instance.markSignedIn();
      context.go(Routes.home);
    } on ApiException catch (e) {
      if (!mounted) return;
      // Wrong, expired or used-up code: the server's sentence says which; the boxes start over.
      if (e.statusCode == 400 || e.statusCode == 429) _code.clear();
      setState(() => _codeError = e.message);
    } catch (_) {
      if (mounted) {
        setState(() => _codeError = 'Sign-in failed. Check your connection and try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _changeEmail() {
    _resendTimer?.cancel();
    setState(() {
      _stage = _LoginStage.email;
      _code.clear();
      _resendIn = 0;
      _codeError = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final inCodeStage = _stage == _LoginStage.code;

    return AppPage(
      title: 'Sign in',
      fallbackRoute: Routes.welcome,
      bodyBuilder: (context, inset) => ListView(
        padding: inset.copyWith(left: AppSpacing.xl, right: AppSpacing.xl),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        children: [
          const SizedBox(height: AppSpacing.sm),
          Text(
            inCodeStage ? 'Check your email' : 'Welcome back',
            style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text.rich(
            inCodeStage
                ? TextSpan(
                    children: [
                      const TextSpan(text: 'Enter the code we sent to '),
                      TextSpan(
                        text: _address,
                        style: TextStyle(color: scheme.onSurface, fontWeight: FontWeight.w600),
                      ),
                      const TextSpan(text: '.'),
                    ],
                  )
                : const TextSpan(text: "Sign in with your email. We'll send you a code."),
            style: theme.textTheme.bodyLarge?.copyWith(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: AppSpacing.xl),
          AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.medium,
            child: inCodeStage ? _codeStage(theme, scheme) : _emailStage(theme, scheme),
          ),
          const SizedBox(height: AppSpacing.xl),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: _busy ? null : _onPrimary,
            child: _busy
                ? SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2.4, color: scheme.onPrimary),
                  )
                : Text(inCodeStage ? 'Sign in' : 'Send code'),
          ),
          const SizedBox(height: AppSpacing.xl),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text('New to Saarthi?', style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
              TextButton(
                onPressed: _busy ? null : () => context.go(Routes.register),
                child: const Text('Create account'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _emailStage(ThemeData theme, ColorScheme scheme) => Column(
    key: const ValueKey('email'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      AutofillGroup(
        child: Form(
          key: _formKey,
          child: TextFormField(
            controller: _email,
            enabled: !_busy,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            textInputAction: TextInputAction.done,
            autocorrect: false,
            autovalidateMode: AutovalidateMode.onUnfocus,
            decoration: InputDecoration(
              labelText: 'Email',
              prefixIcon: const Icon(Iconsax.sms),
              errorText: _emailError,
              errorMaxLines: 3,
            ),
            validator: Validators.validateEmail,
            onChanged: (_) {
              if (_emailError != null || _noAccount) {
                setState(() {
                  _emailError = null;
                  _noAccount = false;
                });
              }
            },
            onFieldSubmitted: (_) => _onPrimary(),
          ),
        ),
      ),
      if (_noAccount)
        Padding(
          padding: const EdgeInsets.only(top: AppSpacing.md),
          child: OutlinedButton.icon(
            onPressed: () => context.go(Routes.register, extra: _address),
            icon: const Icon(Iconsax.user_add, size: 18),
            label: const Text('Create an account with this email'),
          ),
        ),
    ],
  );

  Widget _codeStage(ThemeData theme, ColorScheme scheme) => Column(
    key: const ValueKey('code'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      CodeInput(
        length: AppConfig.otpLength,
        controller: _code,
        enabled: !_busy,
        errorText: _codeError,
        onChanged: (_) {
          if (_codeError != null) setState(() => _codeError = null);
        },
        onCompleted: (code) => _login(otp: code),
      ),
      const SizedBox(height: AppSpacing.sm),
      Row(
        children: [
          TextButton.icon(
            onPressed: _busy ? null : _changeEmail,
            icon: const Icon(Iconsax.edit_2, size: 16),
            label: const Text('Change email'),
          ),
          const Spacer(),
          TextButton(
            onPressed: (_busy || _resendIn > 0) ? null : () => _requestCode(resend: true),
            child: Text(_resendIn > 0 ? 'Resend in ${_resendIn}s' : 'Resend code'),
          ),
        ],
      ),
    ],
  );
}
