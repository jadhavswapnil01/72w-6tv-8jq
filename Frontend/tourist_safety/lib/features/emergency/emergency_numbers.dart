// lib/features/emergency/emergency_numbers.dart  (NEW)
//
// Country-aware emergency numbers, bundled in the app so they work offline.
//
// Which country? In this order:
//   1. the one the user picked (Emergency numbers sheet -> Change),
//   2. [networkIso]: the country of the mobile network the phone is on right now. This is the best
//      automatic signal for a traveller, but it needs a tiny native call
//      (TelephonyManager.getNetworkCountryIso). Not wired yet: pass it in when the saarthi_core
//      channel exists.
//   3. IN, the app's service area.
// The phone's locale is deliberately NOT used: it is the traveller's home country, so a visitor
// from the US in India would get 911.
//
// The numbers below are for the countries a traveller to India is likely to come from or go on to.
// Verify them before each release. India's list was checked against incredibleindia.gov.in,
// india.gov.in and the Ministry of Tourism (tourist helpline 1363 / 1800-11-1363).
// Anything not listed falls back to 112, which GSM phones route to the local emergency number
// in many countries (it is not guaranteed everywhere).
import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:tourist_safety/app/routes.dart';
import 'package:tourist_safety/services/database_service.dart';
import 'package:tourist_safety/utils/app_colors.dart';

class EmergencyLine {
  const EmergencyLine(this.label, this.number);

  final String label;

  /// As shown, e.g. "1800-11-1363".
  final String number;

  /// What the dialer gets.
  String get dial => number.replaceAll(RegExp(r'[^0-9+]'), '');
}

class EmergencyNumbers {
  const EmergencyNumbers({required this.code, required this.name, required this.general, this.lines = const []});

  /// ISO 3166-1 alpha-2, or "EU" / "ZZ".
  final String code;
  final String name;

  /// The one number to dial when unsure.
  final String general;
  final List<EmergencyLine> lines;

  static const _settingKey = 'emergency_country';

  static const _euCodes = {
    'AT', 'BE', 'BG', 'HR', 'CY', 'CZ', 'DK', 'EE', 'FI', 'FR', 'DE', 'GR', 'HU', 'IE', 'IT', 'LV', 'LT', 'LU',
    'MT', 'NL', 'PL', 'PT', 'RO', 'SK', 'SI', 'ES', 'SE',
  };

  static const _eu = EmergencyNumbers(code: 'EU', name: 'European Union', general: '112');

  static const fallback = EmergencyNumbers(code: 'ZZ', name: 'Other country', general: '112');

  static const _table = <String, EmergencyNumbers>{
    'IN': EmergencyNumbers(code: 'IN', name: 'India', general: '112', lines: [
      EmergencyLine('Police', '100'),
      EmergencyLine('Ambulance', '108'),
      EmergencyLine('Ambulance (national)', '102'),
      EmergencyLine('Fire', '101'),
      EmergencyLine('Tourist helpline (24x7)', '1363'),
      EmergencyLine('Tourist helpline (toll free)', '1800-11-1363'),
      EmergencyLine('Women helpline', '181'),
      EmergencyLine('Women in distress', '1091'),
      EmergencyLine('Cyber and UPI fraud', '1930'),
      EmergencyLine('Child helpline', '1098'),
      EmergencyLine('Highway help (NHAI)', '1033'),
      EmergencyLine('Consumer helpline', '1915'),
      EmergencyLine('Road accident', '1073'),
    ]),
    'US': EmergencyNumbers(code: 'US', name: 'United States', general: '911'),
    'CA': EmergencyNumbers(code: 'CA', name: 'Canada', general: '911'),
    'MX': EmergencyNumbers(code: 'MX', name: 'Mexico', general: '911'),
    'PH': EmergencyNumbers(code: 'PH', name: 'Philippines', general: '911'),
    'GB': EmergencyNumbers(code: 'GB', name: 'United Kingdom', general: '999'),
    'AU': EmergencyNumbers(code: 'AU', name: 'Australia', general: '000'),
    'NZ': EmergencyNumbers(code: 'NZ', name: 'New Zealand', general: '111'),
    'JP': EmergencyNumbers(code: 'JP', name: 'Japan', general: '110', lines: [
      EmergencyLine('Police', '110'),
      EmergencyLine('Fire / Ambulance', '119'),
    ]),
    'KR': EmergencyNumbers(code: 'KR', name: 'South Korea', general: '112', lines: [
      EmergencyLine('Police', '112'),
      EmergencyLine('Fire / Ambulance', '119'),
    ]),
    'CN': EmergencyNumbers(code: 'CN', name: 'China', general: '110', lines: [
      EmergencyLine('Police', '110'),
      EmergencyLine('Ambulance', '120'),
      EmergencyLine('Fire', '119'),
    ]),
    'TH': EmergencyNumbers(code: 'TH', name: 'Thailand', general: '191', lines: [
      EmergencyLine('Police', '191'),
      EmergencyLine('Ambulance', '1669'),
      EmergencyLine('Tourist police', '1155'),
    ]),
    'SG': EmergencyNumbers(code: 'SG', name: 'Singapore', general: '999', lines: [
      EmergencyLine('Police', '999'),
      EmergencyLine('Ambulance / Fire', '995'),
    ]),
    'MY': EmergencyNumbers(code: 'MY', name: 'Malaysia', general: '999'),
    'ID': EmergencyNumbers(code: 'ID', name: 'Indonesia', general: '112', lines: [
      EmergencyLine('Police', '110'),
      EmergencyLine('Fire', '113'),
    ]),
    'VN': EmergencyNumbers(code: 'VN', name: 'Vietnam', general: '113', lines: [
      EmergencyLine('Police', '113'),
      EmergencyLine('Fire', '114'),
      EmergencyLine('Ambulance', '115'),
    ]),
    'NP': EmergencyNumbers(code: 'NP', name: 'Nepal', general: '100', lines: [
      EmergencyLine('Police', '100'),
      EmergencyLine('Ambulance', '102'),
      EmergencyLine('Fire', '101'),
      EmergencyLine('Tourist police', '1144'),
    ]),
    'LK': EmergencyNumbers(code: 'LK', name: 'Sri Lanka', general: '119', lines: [
      EmergencyLine('Police', '119'),
      EmergencyLine('Ambulance', '1990'),
    ]),
    'BD': EmergencyNumbers(code: 'BD', name: 'Bangladesh', general: '999'),
    'AE': EmergencyNumbers(code: 'AE', name: 'United Arab Emirates', general: '999', lines: [
      EmergencyLine('Police', '999'),
      EmergencyLine('Ambulance', '998'),
      EmergencyLine('Fire', '997'),
    ]),
    'TR': EmergencyNumbers(code: 'TR', name: 'Turkey', general: '112'),
    'ZA': EmergencyNumbers(code: 'ZA', name: 'South Africa', general: '112', lines: [
      EmergencyLine('Police', '10111'),
      EmergencyLine('Ambulance', '10177'),
    ]),
    'BR': EmergencyNumbers(code: 'BR', name: 'Brazil', general: '190', lines: [
      EmergencyLine('Police', '190'),
      EmergencyLine('Ambulance', '192'),
      EmergencyLine('Fire', '193'),
    ]),
  };

  /// Every country in the picker (the EU counts as one).
  static List<EmergencyNumbers> get all =>
      [..._table.values, _eu, fallback]..sort((a, b) => a.name.compareTo(b.name));

  static EmergencyNumbers forCountry(String? iso) {
    final code = iso?.toUpperCase();
    if (code == null) return fallback;
    if (code == 'EU') return _eu;
    return _table[code] ?? (_euCodes.contains(code) ? _eu : fallback);
  }

  /// The numbers to show now: the user's pick, else the network's country, else India.
  static Future<EmergencyNumbers> resolve({String? networkIso}) async {
    try {
      final picked = await DatabaseService().getSetting(_settingKey);
      if (picked != null && picked.isNotEmpty) return forCountry(picked);
    } catch (e) {
      debugPrint('[emergency] country setting: $e');
    }
    if (networkIso != null && networkIso.isNotEmpty) {
      final byNetwork = forCountry(networkIso);
      if (byNetwork.code != 'ZZ') return byNetwork;
    }
    return _table['IN']!;
  }

  static Future<void> setCountry(String code) => DatabaseService().saveSetting(_settingKey, code);
}

/// Opens the phone dialer with [number] filled in (the user taps call: no permission, no accident).
Future<bool> dialEmergency(String number) async {
  try {
    return await launchUrl(Uri(scheme: 'tel', path: number.replaceAll(RegExp(r'[^0-9+]'), '')));
  } catch (e) {
    debugPrint('[emergency] dialer: $e');
    return false;
  }
}

Future<void> showEmergencyNumbersSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const _EmergencyNumbersSheet(),
  );
}

class _EmergencyNumbersSheet extends StatefulWidget {
  const _EmergencyNumbersSheet();

  @override
  State<_EmergencyNumbersSheet> createState() => _EmergencyNumbersSheetState();
}

class _EmergencyNumbersSheetState extends State<_EmergencyNumbersSheet> {
  EmergencyNumbers? _numbers;

  @override
  void initState() {
    super.initState();
    EmergencyNumbers.resolve().then((n) {
      if (mounted) setState(() => _numbers = n);
    });
  }

  Future<void> _change() async {
    final picked = await showDialog<EmergencyNumbers>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Which country are you in?'),
        children: [
          SizedBox(
            width: double.maxFinite,
            height: 360,
            child: ListView(
              children: [
                for (final c in EmergencyNumbers.all)
                  ListTile(
                    title: Text(c.name),
                    trailing: Text(c.general),
                    selected: c.code == _numbers?.code,
                    onTap: () => Navigator.pop(context, c),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    if (picked == null) return;
    await EmergencyNumbers.setCountry(picked.code);
    if (mounted) setState(() => _numbers = picked);
  }

  @override
  Widget build(BuildContext context) {
    final n = _numbers;
    final scheme = Theme.of(context).colorScheme;
    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        child: n == null
            ? const SizedBox(height: 160, child: Center(child: CircularProgressIndicator()))
            : ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Emergency numbers · ${n.name}',
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                        ),
                      ),
                      TextButton(onPressed: _change, child: const Text('Change')),
                    ],
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: () => dialEmergency(n.general),
                    icon: const Icon(Icons.call),
                    label: Text('Emergency  ${n.general}'),
                    style: FilledButton.styleFrom(
                      backgroundColor: scheme.error,
                      foregroundColor: scheme.onError,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final line in n.lines)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(line.label),
                      subtitle: Text(line.number),
                      trailing: IconButton(
                        icon: Icon(Icons.call_outlined, color: AppColors.primary),
                        tooltip: 'Call ${line.number}',
                        onPressed: () => dialEmergency(line.dial),
                      ),
                    ),
                  const SizedBox(height: 4),
                  OutlinedButton.icon(
                    onPressed: () {
                      final router = GoRouter.of(context);
                      Navigator.of(context).pop();
                      unawaited(router.push(Routes.help));
                    },
                    icon: const Icon(Iconsax.health, size: 18),
                    label: const Text('Nearest hospital, lost passport or phone'),
                  ),
                  if (n.code == 'ZZ')
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        "We don't have local numbers for this country. 112 reaches emergency services on most mobile networks. "
                        'Pick your country with Change if it is listed.',
                        style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}
