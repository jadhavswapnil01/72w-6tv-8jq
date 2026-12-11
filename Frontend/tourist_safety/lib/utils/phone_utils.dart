// lib/utils/phone_utils.dart
//
// International phone handling built on phone_numbers_parser (a pure-Dart port of Google's
// libphonenumber metadata, so validation works for every country, offline).
//
// pubspec:  flutter pub add phone_numbers_parser   (needs >= 9.1 for formatNsn)

import 'package:phone_numbers_parser/phone_numbers_parser.dart';

class PhoneUtils {
  PhoneUtils._();

  /// Region assumed for numbers typed without a leading "+" and no country picked.
  static const IsoCode defaultRegion = IsoCode.IN;

  /// Parses E.164 ("+919876543210") or national digits (using [region]). Null if unparseable.
  static PhoneNumber? tryParse(String? raw, {IsoCode? region}) {
    final text = raw?.trim() ?? '';
    if (text.isEmpty) return null;
    try {
      return text.startsWith('+')
          ? PhoneNumber.parse(text)
          : PhoneNumber.parse(text, destinationCountry: region ?? defaultRegion);
    } catch (_) {
      return null;
    }
  }

  /// "+<country code><national number>" with no spaces.
  static String toE164(PhoneNumber n) => '+${n.countryCode}${n.nsn}';

  /// E.164 string if [raw] is a valid number, otherwise null.
  static String? normalizeToE164(String? raw, {IsoCode? region}) {
    final n = tryParse(raw, region: region);
    return (n != null && n.isValid()) ? toE164(n) : null;
  }

  /// Human-friendly form for lists ("+91 78910 84191"). Falls back to the stored text.
  static String display(String? stored) {
    final n = tryParse(stored);
    if (n == null || !n.isValid()) return stored ?? '';
    // International grouping: the national one keeps the trunk prefix ("+91 078910 84191").
    return n.format(format: PhoneNumberFormat.international);
  }

  /// Dial code digits for a country ("91").
  static String dialCodeOf(IsoCode iso) {
    try {
      return PhoneNumber(isoCode: iso, nsn: '').countryCode;
    } catch (_) {
      return '';
    }
  }

  /// Flag emoji from the ISO alpha-2 code (regional indicator symbols).
  static String flagEmoji(IsoCode iso) {
    final code = iso.name.toUpperCase();
    if (code.length != 2) return '';
    return String.fromCharCodes(code.codeUnits.map((c) => 0x1F1E6 + (c - 0x41)));
  }

  /// Maps an ISO alpha-2 string ("IN") to the parser's enum. Null if the parser has no metadata.
  static IsoCode? isoFromAlpha2(String code) {
    final upper = code.toUpperCase();
    for (final v in IsoCode.values) {
      if (v.name == upper) return v;
    }
    return null;
  }
}
