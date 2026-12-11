// lib/utils/validators.dart  (FULL REPLACEMENT)

import 'package:phone_numbers_parser/phone_numbers_parser.dart';
import 'package:tourist_safety/utils/phone_utils.dart';

class Validators {
  // Letters and combining marks in ANY script (Latin with accents, Devanagari, Arabic, CJK...),
  // plus spaces, hyphen, apostrophes and period: "D'Souza", "Mary-Ann", "José", "अनिल", "J. R. R.".
  // NOTE: backend validation (pydantic etc.) must accept the same set, see BACKEND_REQUIREMENTS.md.
  static final RegExp _nameChars =
      RegExp(r"^[\p{L}\p{M}][\p{L}\p{M}\p{Zs}.'’-]*$", unicode: true);
  static final RegExp _letter = RegExp(r'\p{L}', unicode: true);

  // HTML5 "valid email" character rules, dotted domain required. TLD length is NOT capped
  // (.photography, .museum, .travel ... are all valid); only >= 2 and not all digits.
  static final RegExp _email = RegExp(
    r"^[A-Za-z0-9.!#$%&'*+/=?^_`{|}~-]+@[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?"
    r"(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?)+$",
  );

  /// Trims and collapses inner whitespace. Use this value when sending the name to the server.
  static String cleanName(String? value) =>
      (value ?? '').trim().replaceAll(RegExp(r'\s+'), ' ');

  static String? validateName(String? value) {
    final v = cleanName(value);
    if (v.isEmpty) return 'Full name is required';
    final length = v.runes.length;
    if (length < 2) return 'Name must be at least 2 characters';
    if (length > 80) return 'Name must be 80 characters or fewer';
    if (!_nameChars.hasMatch(v)) {
      return 'Use letters, spaces, hyphens, apostrophes or periods only';
    }
    if (_letter.allMatches(v).length < 2) return 'Name must contain at least 2 letters';
    return null;
  }

  static String? validateEmail(String? value) {
    const message = 'Please enter a valid email address';
    final v = value?.trim() ?? '';
    if (v.isEmpty) return 'Email is required';
    final at = v.lastIndexOf('@');
    if (v.length > 254 || at < 1 || at > 64 || !_email.hasMatch(v)) return message;
    final local = v.substring(0, at);
    if (local.startsWith('.') || local.endsWith('.') || local.contains('..')) return message;
    final tld = v.substring(v.lastIndexOf('.') + 1);
    if (tld.length < 2 || RegExp(r'^\d+$').hasMatch(tld)) return message;
    return null;
  }

  /// Text-only phone validation for fields that are NOT using PhoneInputField.
  /// Accepts "+<country code>..." in any country; digits without "+" are read in [region].
  /// Prefer PhoneInputField + PhoneFieldController.validate() in new code.
  static String? validatePhoneNumber(String? value, {IsoCode region = PhoneUtils.defaultRegion}) {
    if (value == null || value.trim().isEmpty) return 'Phone number is required';
    final n = PhoneUtils.tryParse(value, region: region);
    if (n == null || !n.isValid()) {
      return 'Please enter a valid phone number (include the country code for non-Indian numbers)';
    }
    return null;
  }

  static String? validateOtp(String? value, {int length = 6}) {
    final v = value?.trim() ?? '';
    if (v.isEmpty) return 'Enter the verification code';
    if (v.length != length || !RegExp(r'^\d+$').hasMatch(v)) {
      return 'Enter the $length-digit code';
    }
    return null;
  }

  static String? validateDocumentNumber(String? value) {
    if (value == null || value.trim().isEmpty) {
      return 'Document number is required.';
    }
    if (value.trim().length < 8) {
      return 'Please enter a valid document number.';
    }
    return null;
  }
}
