// lib/features/groups/ui/group_trips.dart
//
// Trips on a group's page: every member's planned places, and a way to bring anyone's into your own,
// added to it, in place of it, or followed so their later changes arrive by themselves.
import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/routes.dart';
import '../../../app/theme/tokens.dart';
import '../../../services/api_service.dart';
import '../../../services/database_service.dart';
import '../../../widgets/app_feedback.dart';
import '../../../widgets/loading_skeleton.dart';
import '../../people/person_avatar.dart';
import 'group_page_parts.dart';

/// One member's trip as the server shares it: where and when, no scores.
class GroupTrip {
  const GroupTrip({required this.touristId, required this.name, required this.isMe, required this.stops});

  factory GroupTrip.fromJson(Map<String, dynamic> j) => GroupTrip(
    touristId: '${j['tourist_id']}',
    name: (j['name'] as String?)?.trim().isNotEmpty == true ? j['name'] as String : 'Member',
    isMe: j['is_me'] == true,
    stops: [for (final s in (j['stops'] as List? ?? const [])) Map<String, dynamic>.from(s as Map)],
  );

  final String touristId;
  final String name;
  final bool isMe;
  final List<Map<String, dynamic>> stops;

  String get firstName => name.split(' ').first;

  /// "3 places · 10 Jan to 14 Jan", or "No places yet".
  String get summary {
    if (stops.isEmpty) return 'No places yet';
    final places = stops.length == 1 ? '1 place' : '${stops.length} places';
    final dates = tripDates(stops);
    return dates == null ? places : '$places · $dates';
  }
}

/// "10 Jan to 14 Jan" across the dated stops; null when none has dates.
String? tripDates(List<Map<String, dynamic>> stops) {
  DateTime? from;
  DateTime? to;
  for (final s in stops) {
    final a = DateTime.tryParse('${s['date_range_start'] ?? ''}');
    final b = DateTime.tryParse('${s['date_range_end'] ?? ''}') ?? a;
    if (a != null && (from == null || a.isBefore(from))) from = a;
    if (b != null && (to == null || b.isAfter(to))) to = b;
  }
  if (from == null || to == null) return null;
  final f = DateFormat('d MMM');
  return DateUtils.isSameDay(from, to) ? f.format(from) : '${f.format(from)} to ${f.format(to)}';
}

/// Who the user's trip follows: their id and name.
typedef TripFollow = ({String touristId, String name});

TripFollow? _followOf(Object? raw) {
  if (raw is! Map || raw['tourist_id'] == null) return null;
  return (touristId: '${raw['tourist_id']}', name: (raw['name'] as String?) ?? 'a groupmate');
}

/// The "Trips" section of a group's page. Loads itself; one row per member with a trip, the user's first.
class GroupTripsSection extends StatefulWidget {
  const GroupTripsSection({super.key, required this.groupId});

  final String groupId;

  @override
  State<GroupTripsSection> createState() => _GroupTripsSectionState();
}

class _GroupTripsSectionState extends State<GroupTripsSection> {
  List<GroupTrip>? _trips;
  TripFollow? _following;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final body = await ApiService().getGroupTrips(widget.groupId);
      if (!mounted) return;
      setState(() {
        _trips = [for (final t in (body['trips'] as List? ?? const [])) GroupTrip.fromJson(Map<String, dynamic>.from(t as Map))];
        _following = _followOf(body['following']);
        _failed = false;
      });
    } catch (e) {
      debugPrint('[group] trips not loaded: $e');
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _open(GroupTrip trip) async {
    final changed = await showGroupTripSheet(context, groupId: widget.groupId, trip: trip, following: _following);
    if (changed == true) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final trips = _trips;
    final shown = trips?.where((t) => t.isMe || t.stops.isNotEmpty).toList();
    final others = shown?.where((t) => !t.isMe).length ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GroupSectionHeading(title: 'Trips', count: others == 0 ? null : others),
        if (trips == null && !_failed)
          LoadingSkeleton(
            child: GroupPanel(
              children: [
                for (final n in const ['Your trip', 'A groupmate'])
                  _TripRow(trip: GroupTrip(touristId: n, name: n, isMe: false, stops: const []), synced: false, onTap: () {}),
              ],
            ),
          )
        else if (trips == null)
          GroupPanel(
            children: [
              ListTile(
                leading: Icon(Iconsax.routing_2, color: scheme.onSurfaceVariant),
                title: const Text('Trips could not be loaded.'),
                trailing: TextButton(
                  onPressed: () {
                    setState(() => _failed = false);
                    unawaited(_load());
                  },
                  child: const Text('Retry'),
                ),
              ),
            ],
          )
        else
          GroupPanel(
            children: [
              for (final t in shown!)
                _TripRow(trip: t, synced: _following?.touristId == t.touristId, onTap: () => _open(t)),
              if (others == 0)
                Padding(
                  padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.md + 2),
                  child: Row(
                    children: [
                      SizedBox(width: 44, child: Icon(Iconsax.people, size: 20, color: scheme.onSurfaceVariant)),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(
                        child: Text(
                          'When groupmates plan places, their trips show here for you to copy.',
                          style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

class _TripRow extends StatelessWidget {
  const _TripRow({required this.trip, required this.synced, required this.onTap});

  final GroupTrip trip;
  final bool synced;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.sm, AppSpacing.md),
        child: Row(
          children: [
            PersonAvatar(id: trip.touristId, name: trip.name, radius: 22),
            const SizedBox(width: AppSpacing.md + 2),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          trip.isMe ? 'Your trip' : "${trip.firstName}'s trip",
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                      if (synced) ...[const SizedBox(width: AppSpacing.xs + 2), GroupMark('Synced', color: scheme.primary)],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    trip.summary,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            if (!trip.isMe)
              Padding(
                padding: const EdgeInsets.only(left: AppSpacing.xs),
                child: Icon(Iconsax.copy, size: 19, color: scheme.primary),
              ),
            Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------------------------------ the sheet

enum _Way { add, replace, follow }

/// A member's trip, place by place, and how to bring it into the user's own. True when the user's trip changed.
Future<bool?> showGroupTripSheet(
  BuildContext context, {
  required String groupId,
  required GroupTrip trip,
  required TripFollow? following,
}) => showModalBottomSheet<bool>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (_) => _TripSheet(groupId: groupId, trip: trip, following: following),
);

class _TripSheet extends StatefulWidget {
  const _TripSheet({required this.groupId, required this.trip, required this.following});

  final String groupId;
  final GroupTrip trip;
  final TripFollow? following;

  @override
  State<_TripSheet> createState() => _TripSheetState();
}

class _TripSheetState extends State<_TripSheet> {
  late _Way _way = widget.following?.touristId == widget.trip.touristId ? _Way.follow : _Way.add;
  bool _busy = false;

  GroupTrip get _trip => widget.trip;
  bool get _synced => widget.following?.touristId == _trip.touristId;

  /// The server's answer becomes the phone's copy of the trip, so the map and Home show it at once.
  Future<void> _saveLocally(List<Map<String, dynamic>> destinations) async {
    final user = await DatabaseService().getUserProfile();
    if (user?.id != null) await DatabaseService().replaceDestinations(user!.id!, destinations);
  }

  Future<void> _bring() async {
    setState(() => _busy = true);
    final router = GoRouter.of(context);
    try {
      final body = await ApiService().copyGroupTrip(
        groupId: widget.groupId,
        fromTouristId: _trip.touristId,
        mode: _way == _Way.add ? 'add' : 'replace',
        keepInSync: _way == _Way.follow,
      );
      await _saveLocally([for (final d in (body['destinations'] as List? ?? const [])) Map<String, dynamic>.from(d as Map)]);
      if (!mounted) return;
      final added = (body['added'] as num?)?.toInt() ?? 0;
      final name = _trip.firstName;
      final message = switch (_way) {
        _Way.add when added == 0 => "You already have all of $name's places.",
        _Way.add => added == 1 ? "Added 1 place from $name's trip." : "Added $added places from $name's trip.",
        _Way.replace => "Your trip is now a copy of $name's.",
        _Way.follow => "Your trip now follows $name's.",
      };
      Navigator.of(context).pop(true);
      AppFeedback.success(context, message, action: SnackBarAction(label: 'See on map', onPressed: () => router.go(Routes.map)));
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      AppFeedback.error(context, AppFeedback.friendly(e, fallback: 'The trip could not be copied. Try again.'));
    }
  }

  Future<void> _stopSync() async {
    setState(() => _busy = true);
    try {
      await ApiService().stopFollowingTrip();
      if (!mounted) return;
      Navigator.of(context).pop(true);
      AppFeedback.success(context, 'Your trip is your own again. Its places stay as they are.');
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      AppFeedback.error(context, AppFeedback.friendly(e, fallback: 'Could not stop syncing. Try again.'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final trip = _trip;
    final following = widget.following;
    final added = trip.stops.length;
    final cta = switch (_way) {
      _Way.add => added == 1 ? 'Add this place' : 'Add these places',
      _Way.replace => 'Replace my trip',
      _Way.follow => "Follow ${trip.firstName}'s trip",
    };
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(AppSpacing.xl, 0, AppSpacing.xl, AppSpacing.xl + MediaQuery.paddingOf(context).bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              PersonAvatar(id: trip.touristId, name: trip.name, radius: 22),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      trip.isMe ? 'Your trip' : "${trip.name}'s trip",
                      style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    Text(trip.summary, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          if (trip.stops.isEmpty)
            _Note(
              icon: Iconsax.map_1,
              text: trip.isMe
                  ? 'Add places on the map, or copy a groupmate\'s trip from this page.'
                  : 'No places planned yet.',
            )
          else
            _Stops(stops: trip.stops),
          const SizedBox(height: AppSpacing.lg),
          if (trip.isMe) ...[
            if (following != null) ...[
              _Note(
                icon: Iconsax.link_21,
                text: "Your trip follows ${following.name}'s. Their changes come to yours by themselves, until you "
                    'change a place yourself.',
              ),
              const SizedBox(height: AppSpacing.md),
              OutlinedButton.icon(
                onPressed: _busy ? null : _stopSync,
                icon: const Icon(Iconsax.link_2, size: 18),
                label: const Text('Stop syncing'),
              ),
            ] else
              const _Note(icon: Iconsax.people, text: 'Everyone in this group can see your trip and copy it into theirs.'),
          ] else if (trip.stops.isNotEmpty) ...[
            Text('Bring it into your trip', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: AppSpacing.sm),
            _WayTile(
              icon: Iconsax.add_square,
              title: 'Add to my trip',
              body: 'Their places join yours. Nothing of yours is removed.',
              selected: _way == _Way.add,
              onTap: () => setState(() => _way = _Way.add),
            ),
            _WayTile(
              icon: Iconsax.repeat,
              title: 'Replace my trip',
              body: 'Your trip becomes a copy of theirs, once.',
              selected: _way == _Way.replace,
              onTap: () => setState(() => _way = _Way.replace),
            ),
            _WayTile(
              icon: Iconsax.link_21,
              title: 'Follow their trip',
              body: 'Stays in sync: when ${trip.firstName} changes a place, yours changes too.',
              selected: _way == _Way.follow,
              onTap: () => setState(() => _way = _Way.follow),
            ),
            const SizedBox(height: AppSpacing.md),
            if (_synced && _way == _Way.follow)
              OutlinedButton.icon(
                onPressed: _busy ? null : _stopSync,
                icon: const Icon(Iconsax.link_2, size: 18),
                label: const Text('Stop syncing'),
              )
            else
              FilledButton.icon(
                onPressed: _busy ? null : _bring,
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                icon: _busy
                    ? SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2, color: scheme.onPrimary))
                    : Icon(_way == _Way.follow ? Iconsax.link_21 : Iconsax.copy, size: 18),
                label: Text(cta),
              ),
          ],
        ],
      ),
    );
  }
}

/// The trip's places in order, joined by a line like a route.
class _Stops extends StatelessWidget {
  const _Stops({required this.stops});

  final List<Map<String, dynamic>> stops;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final f = DateFormat('d MMM');
    return Container(
      constraints: const BoxConstraints(maxHeight: 260),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: AppRadii.lgAll,
      ),
      child: ListView.builder(
        shrinkWrap: true,
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
        itemCount: stops.length,
        itemBuilder: (context, i) {
          final s = stops[i];
          final a = DateTime.tryParse('${s['date_range_start'] ?? ''}');
          final b = DateTime.tryParse('${s['date_range_end'] ?? ''}');
          final when = a == null ? null : (b == null || DateUtils.isSameDay(a, b) ? f.format(a) : '${f.format(a)} to ${f.format(b)}');
          final where = [(s['city'] as String?)?.trim(), when].whereType<String>().where((x) => x.isNotEmpty).join(' · ');
          return IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 48,
                  child: Column(
                    children: [
                      Expanded(child: Container(width: 2, color: i == 0 ? Colors.transparent : scheme.primary.withValues(alpha: 0.3))),
                      Container(
                        width: 24,
                        height: 24,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(color: scheme.primary, shape: BoxShape.circle),
                        child: Text(
                          '${i + 1}',
                          style: theme.textTheme.labelSmall?.copyWith(color: scheme.onPrimary, fontWeight: FontWeight.w800),
                        ),
                      ),
                      Expanded(
                        child: Container(
                          width: 2,
                          color: i == stops.length - 1 ? Colors.transparent : scheme.primary.withValues(alpha: 0.3),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(0, AppSpacing.sm, AppSpacing.md, AppSpacing.sm),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${s['name'] ?? 'Place'}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        if (where.isNotEmpty)
                          Text(where, style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// One way to bring a trip in, as a choice card.
class _WayTile extends StatelessWidget {
  const _WayTile({required this.icon, required this.title, required this.body, required this.selected, required this.onTap});

  final IconData icon;
  final String title;
  final String body;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Semantics(
        selected: selected,
        inMutuallyExclusiveGroup: true,
        button: true,
        child: Material(
          color: selected ? scheme.primaryContainer.withValues(alpha: 0.45) : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: AppRadii.mdAll,
            side: BorderSide(color: selected ? scheme.primary : scheme.outlineVariant, width: selected ? 1.5 : 1),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: selected ? 0.18 : 0.10),
                      borderRadius: AppRadii.smAll,
                    ),
                    child: Icon(icon, size: 19, color: scheme.primary),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                        Text(body, style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Icon(
                    selected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                    size: 22,
                    color: selected ? scheme.primary : scheme.outline,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A short explanation with an icon, in a soft card.
class _Note extends StatelessWidget {
  const _Note({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.08), borderRadius: AppRadii.mdAll),
      child: Row(
        children: [
          Icon(icon, size: 20, color: scheme.primary),
          const SizedBox(width: AppSpacing.md),
          Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
        ],
      ),
    );
  }
}
