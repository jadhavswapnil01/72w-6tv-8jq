// lib/widgets/phone_input_field.dart
//
// Country-aware phone field. The user picks a country (flag + dial code) and types the national
// number; pasting "+44 7911 123456" switches the country automatically. The result is always a
// validated E.164 string (controller.e164).
//
// pubspec:  flutter pub add country_picker phone_numbers_parser
// (Optional: add CountryLocalizations.delegate to MaterialApp.localizationsDelegates to localise
//  country names; without it the picker shows English names.)

import 'package:country_picker/country_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:phone_numbers_parser/phone_numbers_parser.dart';
import 'package:tourist_safety/utils/app_colors.dart';
import 'package:tourist_safety/utils/phone_utils.dart';

class PhoneFieldController extends ChangeNotifier {
  PhoneFieldController({String? initialE164}) {
    setE164(initialE164, notify: false);
    text.addListener(notifyListeners);
  }

  /// The national-number text the user is typing.
  final TextEditingController text = TextEditingController();

  IsoCode _iso = PhoneUtils.defaultRegion;

  IsoCode get iso => _iso;
  set iso(IsoCode value) {
    if (value == _iso) return;
    _iso = value;
    notifyListeners();
  }

  /// "+91"
  String get dialCode => '+${PhoneUtils.dialCodeOf(_iso)}';

  PhoneNumber? get number => PhoneUtils.tryParse(text.text, region: _iso);

  /// Valid E.164 ("+919876543210") or null.
  String? get e164 {
    final n = number;
    return (n != null && n.isValid()) ? PhoneUtils.toE164(n) : null;
  }

  bool get isValid => e164 != null;

  /// Loads an E.164 (or legacy national) number into the field.
  void setE164(String? value, {bool notify = true}) {
    final n = PhoneUtils.tryParse(value);
    if (n == null) {
      text.text = '';
    } else {
      _iso = n.isoCode;
      text.text = n.nsn;
    }
    if (notify) notifyListeners();
  }

  /// If the user typed/pasted "+<country code>...", move the code into the country button.
  void absorbInternationalPrefix() {
    final raw = text.text.trim();
    if (!raw.startsWith('+')) return;
    final n = PhoneUtils.tryParse(raw);
    if (n == null || n.nsn.isEmpty) return;
    _iso = n.isoCode;
    text.value = TextEditingValue(
      text: n.nsn,
      selection: TextSelection.collapsed(offset: n.nsn.length),
    );
  }

  String? validate() {
    if (text.text.trim().isEmpty) return 'Phone number is required';
    final n = number;
    if (n == null || !n.isValid()) return 'Enter a valid phone number for $dialCode';
    return null;
  }

  @override
  void dispose() {
    text.removeListener(notifyListeners);
    text.dispose();
    super.dispose();
  }
}

class PhoneInputField extends StatefulWidget {
  const PhoneInputField({
    super.key,
    required this.controller,
    this.enabled = true,
    this.hintText = 'Mobile number',
    this.textInputAction,
    this.onSubmitted,
    this.extraValidator,
  });

  final PhoneFieldController controller;
  final bool enabled;
  final String hintText;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onSubmitted;

  /// A further check once the number itself is valid, such as "already on another account".
  final String? Function()? extraValidator;

  @override
  State<PhoneInputField> createState() => _PhoneInputFieldState();
}

class _PhoneInputFieldState extends State<PhoneInputField> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_rebuild);
  }

  @override
  void didUpdateWidget(covariant PhoneInputField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_rebuild);
      widget.controller.addListener(_rebuild);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_rebuild);
    super.dispose();
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  void _pickCountry() {
    showCountryPicker(
      context: context,
      showPhoneCode: true,
      favorite: const ['IN', 'US', 'GB', 'AU', 'CA', 'DE', 'FR', 'JP'],
      countryListTheme: CountryListThemeData(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        bottomSheetHeight: 520,
        backgroundColor: AppColors.surface,
        textStyle: TextStyle(color: AppColors.textPrimary, fontSize: 16),
        searchTextStyle: TextStyle(color: AppColors.textPrimary, fontSize: 16),
      ),
      onSelect: (Country country) {
        final iso = PhoneUtils.isoFromAlpha2(country.countryCode);
        if (iso == null) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            const SnackBar(content: Text('Phone numbers for that country are not supported yet.')),
          );
          return;
        }
        widget.controller.iso = iso;
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final enabled = widget.enabled;
    OutlineInputBorder border(Color color, [double width = 1]) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: color, width: width),
        );

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: TextFormField(
        controller: c.text,
        enabled: enabled,
        keyboardType: TextInputType.phone,
        textInputAction: widget.textInputAction,
        autofillHints: const [AutofillHints.telephoneNumberNational],
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9+\s\-()]'))],
        onChanged: (_) => c.absorbInternationalPrefix(),
        onFieldSubmitted: widget.onSubmitted,
        validator: (_) => c.validate() ?? widget.extraValidator?.call(),
        style: TextStyle(
          fontSize: 16,
          color: enabled ? AppColors.textPrimary : AppColors.textHint,
        ),
        decoration: InputDecoration(
          hintText: widget.hintText,
          hintStyle: TextStyle(color: AppColors.textHint, fontSize: 16),
          filled: true,
          fillColor: enabled ? AppColors.surface : AppColors.background,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          prefixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
          prefixIcon: Padding(
            padding: const EdgeInsets.only(left: 8, right: 4),
            child: InkWell(
              onTap: enabled ? _pickCountry : null,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(PhoneUtils.flagEmoji(c.iso), style: const TextStyle(fontSize: 20)),
                    const SizedBox(width: 6),
                    Text(
                      c.dialCode,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: enabled ? AppColors.textPrimary : AppColors.textHint,
                      ),
                    ),
                    if (enabled)
                      Icon(Icons.arrow_drop_down, color: AppColors.textSecondary),
                  ],
                ),
              ),
            ),
          ),
          border: border(AppColors.border),
          enabledBorder: border(AppColors.border),
          disabledBorder: border(AppColors.border),
          focusedBorder: border(AppColors.primary, 2),
          errorBorder: border(AppColors.error),
          focusedErrorBorder: border(AppColors.error, 2),
        ),
      ),
    );
  }
}
