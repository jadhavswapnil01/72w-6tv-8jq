import 'package:flutter/foundation.dart';
import 'package:saarthi_core/saarthi_core.dart';

@immutable
class EmergencyNumbers {
  const EmergencyNumbers(this.country, this.general, {this.police, this.ambulance, this.fire, this.tourist});

  /// ISO 3166-1 alpha-2.
  final String country;

  /// The number to dial first.
  final String general;
  final String? police;
  final String? ambulance;
  final String? fire;

  /// Tourist helpline or tourist police.
  final String? tourist;

  /// No network country known (airplane mode, no SIM): the app is for India, and 112 works there.
  static const fallback = EmergencyNumbers('IN', '112', police: '100', ambulance: '102', fire: '101', tourist: '1363');

  static EmergencyNumbers forCountry(String? iso) {
    if (iso == null || iso.isEmpty) return fallback;
    final code = iso.toUpperCase();
    return _table[code] ?? EmergencyNumbers(code, '112');
  }

  /// Looks at the network the phone is on right now.
  static Future<EmergencyNumbers> detect() async {
    try {
      return forCountry(await SaarthiCore.getNetworkCountryIso());
    } catch (e) {
      debugPrint('[emergency] country unknown: $e');
      return fallback;
    }
  }
}

const _eu = [
  'AT', 'BE', 'BG', 'HR', 'CY', 'CZ', 'DK', 'EE', 'FI', 'FR', 'DE', 'GR', 'HU', 'IE', 'IT', 'LV', 'LT', 'LU', 'MT',
  'NL', 'PL', 'PT', 'RO', 'SK', 'SI', 'ES', 'SE', 'CH', 'NO', 'IS', 'TR', 'RU', 'ID', //
];

final Map<String, EmergencyNumbers> _table = {
  for (final c in _eu) c: EmergencyNumbers(c, '112'),
  'IN': EmergencyNumbers.fallback,
  'US': const EmergencyNumbers('US', '911'),
  'CA': const EmergencyNumbers('CA', '911'),
  'MX': const EmergencyNumbers('MX', '911'),
  'GB': const EmergencyNumbers('GB', '999', police: '999', ambulance: '999', fire: '999'),
  'AU': const EmergencyNumbers('AU', '000'),
  'NZ': const EmergencyNumbers('NZ', '111'),
  'JP': const EmergencyNumbers('JP', '110', police: '110', ambulance: '119', fire: '119'),
  'CN': const EmergencyNumbers('CN', '110', police: '110', ambulance: '120', fire: '119'),
  'KR': const EmergencyNumbers('KR', '112', police: '112', ambulance: '119', fire: '119'),
  'SG': const EmergencyNumbers('SG', '999', police: '999', ambulance: '995', fire: '995'),
  'MY': const EmergencyNumbers('MY', '999'),
  'TH': const EmergencyNumbers('TH', '191', police: '191', ambulance: '1669', tourist: '1155'),
  'VN': const EmergencyNumbers('VN', '113', police: '113', fire: '114', ambulance: '115'),
  'AE': const EmergencyNumbers('AE', '999', police: '999', ambulance: '998', fire: '997'),
  'NP': const EmergencyNumbers('NP', '100', police: '100', ambulance: '102', tourist: '1144'),
  'LK': const EmergencyNumbers('LK', '119', police: '119', ambulance: '1990', tourist: '1912'),
  'BD': const EmergencyNumbers('BD', '999'),
  'PK': const EmergencyNumbers('PK', '15', police: '15', ambulance: '1122'),
  'ZA': const EmergencyNumbers('ZA', '112', police: '10111', ambulance: '10177'),
  'BR': const EmergencyNumbers('BR', '190', police: '190', ambulance: '192', fire: '193'),
  'EG': const EmergencyNumbers('EG', '122', police: '122', ambulance: '123', tourist: '126'),
};
