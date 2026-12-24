// lib/features/map/people_on_map.dart
//
// Who shares their live location with one of the traveller's groups right now.
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/presentation.dart';
import '../../services/api_service.dart';
import '../../utils/app_colors.dart';
import '../ai/assistant/city_context.dart' show Whereabouts;
import '../groups/group_repository.dart';
import '../near/near.dart' show metresText;

@immutable
class PersonOnMap {
  const PersonOnMap({
    required this.id,
    required this.name,
    required this.lat,
    required this.lng,
    required this.groupId,
    required this.group,
    this.seen,
    this.missed = false,
  });

  final String id, name, groupId, group;
  final double lat, lng;

  /// When they were there.
  final DateTime? seen;

  /// They did not say that they arrived ("Walk me home").
  final bool missed;

  Color get color => Colors.primaries[id.hashCode.abs() % Colors.primaries.length];

  /// Longer ago than a live location usually takes.
  bool old(DateTime now) => seen == null || now.difference(seen!) > const Duration(minutes: 15);
}

/// Null when no group could be asked. Somebody in several groups stands there once, where they were last.
Future<List<PersonOnMap>?> peopleSharing() async {
  final me = await GroupRepository.instance.currentUserId();
  final groups = [
    for (final g in await GroupRepository.instance.cached())
      if (!g.isExpired) g,
  ];
  final all = <String, PersonOnMap>{};
  var answered = groups.isEmpty;
  await Future.wait([
    for (final g in groups.take(8))
      () async {
        try {
          for (final row in await ApiService().getGroupLive(g.groupId)) {
            final id = row['tourist_id']?.toString(), at = (row['timestamp'] as num?)?.toInt();
            final lat = (row['lat'] as num?)?.toDouble(), lng = (row['lon'] as num?)?.toDouble();
            if (id == null || id == me || lat == null || lng == null) continue;
            final seen = at == null ? null : DateTime.fromMillisecondsSinceEpoch(at), known = all[id]?.seen;
            if (all.containsKey(id) && (seen == null || known != null && !seen.isAfter(known))) continue;
            final name = '${row['name'] ?? ''}'.trim();
            all[id] = PersonOnMap(
              id: id,
              name: name.isEmpty ? 'Member' : name,
              lat: lat,
              lng: lng,
              groupId: g.groupId,
              group: g.name,
              seen: seen,
              missed: row['checkin'] is Map && (row['checkin'] as Map)['state'] == 'escalated',
            );
          }
          answered = true;
        } catch (e) {
          debugPrint('[map] who shares in a group: $e');
        }
      }(),
  ]);
  return answered ? (all.values.toList()..sort((a, b) => a.name.compareTo(b.name))) : null;
}

enum PersonDo { way, group }

/// Somebody of a group was tapped: when they were there, how far that is, the way to them.
Future<PersonDo?> showPerson(BuildContext context, PersonOnMap p, {double? metres}) => showQuickCard<PersonDo>(
  context,
  builder: (context) {
    final now = DateTime.now(), old = p.old(now);
    final when = p.seen == null ? 'Some time ago' : Whereabouts.agoText(now.difference(p.seen!));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            CircleAvatar(
              radius: 24,
              backgroundColor: p.color,
              child: Text(
                p.name.characters.take(2).toString().toUpperCase(),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Colors.white),
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    p.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
                  ),
                  Text(
                    p.group,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        Wrap(
          spacing: AppSpacing.lg,
          runSpacing: AppSpacing.sm,
          children: [
            for (final (icon, text, warn) in [
              (Iconsax.clock, 'Here $when', old),
              if (metres != null) (Iconsax.routing_2, '${metresText(metres)} from you', false),
              if (p.missed) (Iconsax.warning_2, 'Missed their check-in', true),
            ])
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 16, color: warn ? AppColors.warningText : AppColors.textSecondary),
                  const SizedBox(width: 6),
                  Text(
                    text,
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                  ),
                ],
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.lg),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: () => Navigator.pop(context, PersonDo.way),
                icon: const Icon(Iconsax.routing_2, size: 18),
                label: const Text('Way there'),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: FilledButton.tonalIcon(
                onPressed: () => Navigator.pop(context, PersonDo.group),
                icon: const Icon(Iconsax.people, size: 18),
                label: const Text('Group map'),
              ),
            ),
          ],
        ),
      ],
    );
  },
);
