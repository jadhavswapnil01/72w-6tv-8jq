import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:iconsax/iconsax.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/theme/tokens.dart';
import '../../core/emergency/emergency_numbers.dart';
import '../../services/database_service.dart';
import '../../utils/app_colors.dart';
import 'sos_controller.dart';

typedef SosContact = ({String name, String phone});

/// ADAPT: reads the user's emergency contacts. `getEmergencyContacts` and the column names are
/// my guess from the saveEmergencyContact(name, phoneNumber, relationship) calls in ApiService.
Future<List<SosContact>> loadSosContacts() async {
  final db = DatabaseService();
  final user = await db.getUserProfile();
  final id = user?.id;
  if (id == null) return const [];
  final rows = await db.getEmergencyContacts(id);
  final out = <SosContact>[];
  for (final r in rows) {
    final phone = '${r['phone_number'] ?? r['phone'] ?? ''}'.replaceAll(RegExp(r'[^\d+]'), '');
    if (phone.isEmpty) continue;
    out.add((name: '${r['name'] ?? 'Contact'}', phone: phone));
  }
  return out;
}

/// What the message says: what happened, where (a map link works in any app), and what to do.
String sosMessage(SosState s) {
  final at = s.at;
  final where = at == null
      ? 'My location is not known yet.'
      : 'My location: https://maps.google.com/?q=${at.lat.toStringAsFixed(5)},${at.lon.toStringAsFixed(5)}';
  return 'SOS from Saarthi: I need help (${s.kind.label}). $where Please call me, or call emergency services.';
}

/// `sms:` with several recipients and a body. The body is percent-encoded (a form-encoded space would show as "+").
Uri smsUri(List<String> phones, String body) =>
    Uri(scheme: 'sms', path: phones.join(','), query: 'body=${Uri.encodeComponent(body)}');

/// Shown while the server has not been reached.
class SosFallbackCard extends StatefulWidget {
  const SosFallbackCard({super.key, required this.state, required this.numbers, this.loader = loadSosContacts});

  final SosState state;
  final EmergencyNumbers numbers;
  final Future<List<SosContact>> Function() loader;

  @override
  State<SosFallbackCard> createState() => _SosFallbackCardState();
}

class _SosFallbackCardState extends State<SosFallbackCard> {
  List<SosContact> _contacts = const [];

  @override
  void initState() {
    super.initState();
    unawaited(widget.loader().then((c) {
      if (mounted) setState(() => _contacts = c);
    }, onError: (Object e) => debugPrint('[sos] contacts not read: $e')));
  }

  Future<void> _open(Uri uri) async {
    var ok = false;
    try {
      ok = await launchUrl(uri);
    } catch (e) {
      debugPrint('[sos] could not open $uri: $e');
    }
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not open the messaging app.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final body = sosMessage(widget.state);
    final shown = _contacts.take(3).toList();
    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadii.lgAll,
        border: Border.all(color: AppColors.warning.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('No internet? Reach someone directly',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Texts and calls often work without data. The message opens ready to send: just tap Send.',
            style: TextStyle(fontSize: 13, height: 1.35, color: AppColors.textSecondary),
          ),
          const SizedBox(height: AppSpacing.sm),
          if (shown.isEmpty)
            Text('Add emergency contacts in your profile to message them from here.',
                style: TextStyle(fontSize: 13, color: AppColors.textSecondary))
          else ...[
            for (final c in shown)
              Row(
                children: [
                  Expanded(child: Text(c.name, style: TextStyle(fontSize: 15, color: AppColors.textPrimary))),
                  IconButton(
                    tooltip: 'Text ${c.name}',
                    icon: Icon(Iconsax.message, color: AppColors.primary),
                    onPressed: () => unawaited(_open(smsUri([c.phone], body))),
                  ),
                  IconButton(
                    tooltip: 'Call ${c.name}',
                    icon: Icon(Iconsax.call, color: AppColors.primary),
                    onPressed: () => unawaited(_open(Uri(scheme: 'tel', path: c.phone))),
                  ),
                ],
              ),
            const SizedBox(height: AppSpacing.xs),
            FilledButton.tonalIcon(
              onPressed: () => unawaited(_open(smsUri([for (final c in shown) c.phone], body))),
              icon: const Icon(Iconsax.message),
              label: const Text('Text all contacts'),
            ),
          ],
        ],
      ),
    );
  }
}
