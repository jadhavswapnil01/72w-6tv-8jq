import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../services/api_service.dart';
import '../../services/database_service.dart';
import '../../utils/app_colors.dart';
import '../ai/assistant/chat_cards.dart' show CardChanged;

/// One row of a proposed emergency-profile change: a contact or a health note, added or removed.
@immutable
class ProfileEdit {
  const ProfileEdit({required this.add, required this.contact, this.name = '', this.phone = '', this.relation = '', this.text = ''});

  factory ProfileEdit.fromJson(Map<String, Object?> j) => ProfileEdit(
    add: j['op'] != 'remove',
    contact: j['what'] == 'contact',
    name: '${j['name'] ?? ''}'.trim(),
    phone: '${j['phone'] ?? ''}'.trim(),
    relation: '${j['relation'] ?? ''}'.trim(),
    text: '${j['text'] ?? ''}'.trim(),
  );

  final bool add;
  final bool contact;
  final String name;
  final String phone;
  final String relation;
  final String text;
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

/// The last ten digits: "+91 98765 43210" and "09876543210" are the same number.
String _digits(String s) {
  final d = s.replaceAll(RegExp(r'\D'), '');
  return d.length > 10 ? d.substring(d.length - 10) : d;
}

/// The profile after [edits]: contacts (the local table's shape) and health notes, plus what was not found.
({List<Map<String, dynamic>> contacts, List<String> health, List<String> missing}) applyProfileEdits(
  List<Map<String, dynamic>> contacts,
  List<String> health,
  List<ProfileEdit> edits,
) {
  final c = [for (final x in contacts) Map<String, dynamic>.of(x)];
  final h = List<String>.of(health);
  final missing = <String>[];
  bool same(Map<String, dynamic> x, ProfileEdit e) {
    final phone = _digits('${x['phone_number'] ?? x['phone'] ?? ''}');
    if (e.phone.isNotEmpty && phone.isNotEmpty && phone == _digits(e.phone)) return true;
    final name = '${x['name'] ?? ''}'.toLowerCase().trim();
    final want = e.name.toLowerCase();
    return want.isNotEmpty && name.isNotEmpty && (name == want || name.contains(want) || want.contains(name));
  }

  for (final e in edits) {
    if (e.contact) {
      final at = c.indexWhere((x) => same(x, e));
      if (e.add) {
        if (at >= 0) {
          c[at] = {...c[at], 'name': e.name, 'phone_number': e.phone, if (e.relation.isNotEmpty) 'relationship': e.relation};
        } else {
          c.add({'name': e.name, 'phone_number': e.phone, 'relationship': e.relation.isEmpty ? 'Other' : e.relation});
        }
      } else if (at >= 0) {
        c.removeAt(at);
      } else {
        missing.add(e.name.isNotEmpty ? e.name : e.phone);
      }
    } else {
      final want = e.text.toLowerCase();
      final at = h.indexWhere((x) => x.toLowerCase() == want || x.toLowerCase().contains(want) || want.contains(x.toLowerCase()));
      if (e.add) {
        if (at < 0) h.add(e.text);
      } else if (at >= 0) {
        h.removeAt(at);
      } else {
        missing.add(e.text);
      }
    }
  }
  return (contacts: c, health: h, missing: missing);
}

/// Saarthi's proposed change to the emergency profile, in chat: each contact or health note to add or
/// remove, and Keep (with Undo). Nothing changes until the traveller taps Keep.
class ProfileChangeCard extends StatefulWidget {
  const ProfileChangeCard({super.key, required this.card, required this.onChanged});

  final Map<String, Object?> card;
  final CardChanged onChanged;

  @override
  State<ProfileChangeCard> createState() => _ProfileChangeCardState();
}

class _ProfileChangeCardState extends State<ProfileChangeCard> {
  bool _busy = false;

  Map<String, Object?> get card => widget.card;

  List<ProfileEdit> get _edits => [
    for (final c in (card['changes'] as List? ?? const []).whereType<Map>()) ProfileEdit.fromJson(c.cast<String, Object?>()),
  ];

  void _mark(String state, String summary) => widget.onChanged({...card, 'state': state}, summary: summary);

  static Future<({List<Map<String, dynamic>> contacts, List<String> health})> _current() async {
    final db = DatabaseService();
    final id = (await db.getUserProfile())?.id;
    if (id == null) throw StateError('signed out');
    final contacts = await db.getEmergencyContacts(id);
    final health = [for (final c in await db.getMedicalConditions(id)) '${c['condition_name'] ?? ''}'.trim()]
      ..removeWhere((s) => s.isEmpty);
    return (contacts: contacts, health: health);
  }

  static Future<void> _save(List<Map<String, dynamic>> contacts, List<String> health) async {
    final api = ApiService();
    await api.updateEmergencyProfile(contacts: contacts, conditions: health);
    try {
      await api.syncUserDataFromServer();
    } catch (e) {
      debugPrint('[profile-change] saved, local refresh failed: $e');
    }
  }

  Future<void> _keep() async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _busy = true);
    try {
      final before = await _current();
      final after = applyProfileEdits(before.contacts, before.health, _edits);
      await _save(after.contacts, after.health);
      if (!mounted) return;
      final title = '${card['title'] ?? 'the change'}';
      _mark('kept', 'The traveller kept the emergency profile change "$title".');
      messenger?.showSnackBar(
        SnackBar(
          persist: MediaQuery.accessibleNavigationOf(context),
          behavior: SnackBarBehavior.floating,
          content: Text(after.missing.isEmpty ? 'Saved to your emergency profile' : 'Saved. Not found: ${after.missing.join(', ')}'),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () async {
              try {
                await _save(before.contacts, before.health);
                _mark('undone', 'The traveller undid the emergency profile change "$title".');
              } catch (_) {
                messenger.showSnackBar(const SnackBar(content: Text('Could not undo. Check the internet and try again.')));
              }
            },
          ),
        ),
      );
    } on ApiException catch (e) {
      messenger?.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      messenger?.showSnackBar(const SnackBar(content: Text('Could not save. Check the internet and try again.')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final edits = _edits;
    final state = '${card['state'] ?? ''}';
    final kept = state == 'kept';
    final undone = state == 'undone';
    const green = Color(0xFF0E9F6E);
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadii.lgAll,
        border: Border.all(color: kept ? green.withValues(alpha: 0.5) : AppColors.border),
      ),
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconDisc(Iconsax.shield_tick, size: 36, color: AppColors.error),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${card['title'] ?? 'A change to your emergency profile'}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                    ),
                    Text('Seen by helpers when you raise SOS', style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          for (final e in edits) _EditRow(e: e),
          const SizedBox(height: AppSpacing.xs),
          if (kept || undone)
            Row(
              children: [
                Icon(kept ? Iconsax.tick_circle : Iconsax.undo, size: 18, color: kept ? green : AppColors.textSecondary),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Text(
                    kept ? 'Saved to your profile' : 'Undone',
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                  ),
                ),
                TextButton(onPressed: () => context.push(Routes.settingsEmergencyProfile), child: const Text('Open profile')),
              ],
            )
          else
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : () => context.push(Routes.settingsEmergencyProfile),
                    icon: const Icon(Iconsax.edit_2, size: 16),
                    label: const Text('Edit myself'),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _busy || edits.isEmpty ? null : _keep,
                    icon: _busy
                        ? const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Icon(Iconsax.tick_circle, size: 16),
                    label: const Text('Keep'),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _EditRow extends StatelessWidget {
  const _EditRow({required this.e});

  final ProfileEdit e;

  @override
  Widget build(BuildContext context) {
    final color = e.add ? const Color(0xFF0E9F6E) : AppColors.errorText;
    final icon = switch ((e.contact, e.add)) {
      (true, true) => Iconsax.user_add,
      (true, false) => Iconsax.user_remove,
      (false, true) => Iconsax.heart_add,
      (false, false) => Iconsax.heart_remove,
    };
    final head = e.contact ? (e.name.isNotEmpty ? e.name : e.phone) : e.text;
    final sub = e.contact
        ? ([if (e.name.isNotEmpty) e.phone, e.relation].where((s) => s.isNotEmpty).join('  ·  ').ifEmpty('Emergency contact'))
        : 'Health note';
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Row(
        children: [
          IconDisc(icon, size: 32, iconSize: 16, color: color),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  head,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                    decoration: e.add ? null : TextDecoration.lineThrough,
                  ),
                ),
                if (sub.isNotEmpty)
                  Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: 2),
            decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: AppRadii.pillAll),
            child: Text(e.add ? 'Add' : 'Remove', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: color)),
          ),
        ],
      ),
    );
  }
}
