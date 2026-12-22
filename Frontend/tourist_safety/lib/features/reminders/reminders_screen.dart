// lib/features/reminders/reminders_screen.dart
//
// Place reminders: the list (what, where, how close, alarm or notification, once or every time) and the sheet that
// sets one. A reminder is a note and a place; the place comes from a search, the trip, or where the phone is now.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:tourist_safety/core/ui/flush_icon.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../app/theme/tokens.dart';
import '../../core/location/location_service.dart';
import '../../core/permissions/permission_orchestrator.dart';
import '../../core/permissions/system_permissions.dart';
import '../../core/places/places_client.dart';
import '../../core/ui/glance.dart';
import '../../services/database_service.dart';
import '../../widgets/app_page.dart';
import 'place_reminders.dart';

const _teal = Color(0xFF0D9488);
const _amber = Color(0xFFF59E0B);

class RemindersScreen extends StatefulWidget {
  const RemindersScreen({super.key});

  @override
  State<RemindersScreen> createState() => _RemindersScreenState();
}

class _RemindersScreenState extends State<RemindersScreen> {
  final _store = PlaceReminders.instance;

  @override
  void initState() {
    super.initState();
    unawaited(_store.load());
  }

  Future<void> _add() async {
    final saved = await showReminderSheet(context);
    if (saved && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Reminder set')));
    }
  }

  Future<void> _remove(PlaceReminder r) async {
    HapticFeedback.selectionClick();
    await _store.remove(r.id);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Removed: ${r.note.isEmpty ? r.place : r.note}'),
        action: SnackBarAction(label: 'Undo', onPressed: () => unawaited(_store.save(r))),
      ),
    );
  }

  Future<void> _allow() async {
    try {
      await permissions.fix(Feature.guardian, Need.backgroundLocation);
    } catch (e) {
      debugPrint('[reminders] background location: $e');
    }
    await _store.rewatch();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: ValueListenableBuilder<RemindersState>(
        valueListenable: _store.state,
        builder: (context, s, _) => AppPage.list(
          title: 'Place reminders',
          onRefresh: _store.load,
          children: [
            const _Hero(),
            const SizedBox(height: AppSpacing.lg),
            if (s.reminders.isNotEmpty && !s.permitted) ...[
              _Problem(
                text: 'Allow location all the time, so reminders work with Saarthi closed',
                action: 'Allow',
                onTap: _allow,
              ),
              const SizedBox(height: AppSpacing.md),
            ] else if (s.reminders.isNotEmpty && s.problem != null) ...[
              _Problem(text: s.problem!, action: 'Try again', onTap: _store.rewatch),
              const SizedBox(height: AppSpacing.md),
            ],
            if (s.reminders.isEmpty)
              _Empty(onAdd: _add)
            else ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${s.reminders.length} waiting',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  if (s.watching > 0)
                    Row(
                      children: [
                        const Icon(Iconsax.radar_1, size: 16, color: _teal),
                        const SizedBox(width: AppSpacing.xs),
                        Text('Watching', style: Theme.of(context).textTheme.labelMedium?.copyWith(color: _teal)),
                      ],
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              for (final r in s.reminders) ...[
                Dismissible(
                  key: ValueKey(r.id),
                  direction: DismissDirection.endToStart,
                  background: Container(
                    alignment: Alignment.centerRight,
                    padding: const EdgeInsets.only(right: AppSpacing.xl),
                    decoration: BoxDecoration(color: Colors.red.withValues(alpha: 0.12), borderRadius: AppRadii.lgAll),
                    child: const Icon(Iconsax.trash, color: Colors.red),
                  ),
                  onDismissed: (_) => _remove(r),
                  child: _ReminderCard(
                    reminder: r,
                    onTap: () => showReminderSheet(context, editing: r),
                    onRemove: () => _remove(r),
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
              ],
              const SizedBox(height: 80),
            ],
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _add,
        icon: const Icon(Iconsax.add),
        label: const Text('New reminder'),
      ),
    );
  }
}

/// What it does, in three icons.
class _Hero extends StatelessWidget {
  const _Hero();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const steps = [
      (Iconsax.note_text, 'Write it', Color(0xFF6366F1)),
      (Iconsax.location, 'Pick the place', _teal),
      (Iconsax.notification_bing, 'Hear it there', _amber),
    ];
    return Row(
      children: [
        for (final s in steps) ...[
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.md, horizontal: AppSpacing.xs),
              decoration: BoxDecoration(color: s.$3.withValues(alpha: 0.10), borderRadius: AppRadii.lgAll),
              child: Column(
                children: [
                  Icon(s.$1, color: s.$3, size: 22),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    s.$2,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
          ),
          if (s != steps.last) const SizedBox(width: AppSpacing.sm),
        ],
      ],
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    const ideas = [
      (Iconsax.coffee, 'Buy tea when I reach Coonoor'),
      (Iconsax.call, 'Call home when I land'),
      (Iconsax.ticket, 'Show my ticket at the lake gate'),
      (Iconsax.bag_2, 'Pick up the parcel near the hotel'),
    ];
    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: AppRadii.xlAll,
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const IconDisc(Iconsax.location_tick, color: _teal, size: 48),
          const SizedBox(height: AppSpacing.md),
          Text('Nothing to remember yet', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: AppSpacing.md),
          for (final i in ideas) ...[
            PointLine(icon: i.$1, text: i.$2, color: _teal),
            const SizedBox(height: AppSpacing.sm),
          ],
          const SizedBox(height: AppSpacing.sm),
          FilledButton.icon(
            onPressed: onAdd,
            icon: const Icon(Iconsax.add),
            label: const Text('Set one'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          ),
          const SizedBox(height: AppSpacing.sm),
          PointLine(
            icon: Iconsax.message_text,
            text: 'Or tell Saarthi: "remind me to buy tea when I reach Coonoor"',
            color: scheme.onSurfaceVariant,
          ),
        ],
      ),
    );
  }
}

class _Problem extends StatelessWidget {
  const _Problem({required this.text, required this.action, required this.onTap});

  final String text;
  final String action;
  final Future<void> Function() onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(color: _amber.withValues(alpha: 0.12), borderRadius: AppRadii.lgAll),
      child: Row(
        children: [
          const Icon(Iconsax.warning_2, color: _amber),
          const SizedBox(width: AppSpacing.md),
          Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
          TextButton(onPressed: () => unawaited(onTap()), child: Text(action)),
        ],
      ),
    );
  }
}

class _ReminderCard extends StatelessWidget {
  const _ReminderCard({required this.reminder, required this.onTap, required this.onRemove});

  final PlaceReminder reminder;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final r = reminder;
    final color = r.alarm ? _amber : _teal;
    return Material(
      color: scheme.surfaceContainerLow,
      borderRadius: AppRadii.lgAll,
      child: InkWell(
        borderRadius: AppRadii.lgAll,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.xs, AppSpacing.md),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              IconDisc(r.alarm ? Iconsax.alarm : Iconsax.notification_bing, color: color, size: 40),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      r.note.isEmpty ? 'Reminder' : r.note,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Icon(Iconsax.location, size: 14, color: scheme.onSurfaceVariant),
                        const SizedBox(width: AppSpacing.xs),
                        Expanded(
                          child: Text(
                            r.place,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Wrap(
                      spacing: AppSpacing.xs,
                      runSpacing: AppSpacing.xs,
                      children: [
                        _Tag(icon: Iconsax.radar_1, text: r.reach.label),
                        _Tag(
                          icon: r.alarm ? Iconsax.alarm : Iconsax.notification,
                          text: r.alarm ? 'Alarm' : 'Notification',
                        ),
                        _Tag(
                          icon: r.repeat ? Iconsax.repeat : Iconsax.tick_circle,
                          text: r.repeat ? 'Every time' : 'Once',
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Remove',
                icon: Icon(Iconsax.trash, size: 20, color: scheme.onSurfaceVariant),
                onPressed: onRemove,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: 3),
      decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: AppRadii.pillAll),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: scheme.onSurfaceVariant),
          const SizedBox(width: 4),
          Text(text, style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
        ],
      ),
    );
  }
}

// ───────────────────────── the sheet ─────────────────────────

/// A place the reminder can be tied to.
@immutable
class ReminderPlace {
  const ReminderPlace(this.name, this.lat, this.lon, {this.city = false});

  final String name;
  final double lat;
  final double lon;

  /// A city or town: "Entering the city" fits better than a 200 m circle.
  final bool city;
}

/// Opens the "New reminder" sheet ([editing]: change one). [note], [place], [search], [reach] and [alarm] prefill it
/// (from chat). True once saved.
Future<bool> showReminderSheet(
  BuildContext context, {
  PlaceReminder? editing,
  String? note,
  ReminderPlace? place,
  String? search,
  ReminderReach? reach,
  bool alarm = false,
}) async {
  final saved = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) =>
        _ReminderSheet(editing: editing, note: note, place: place, search: search, reach: reach, alarm: alarm),
  );
  return saved ?? false;
}

class _ReminderSheet extends StatefulWidget {
  const _ReminderSheet({this.editing, this.note, this.place, this.search, this.reach, this.alarm = false});

  final PlaceReminder? editing;
  final String? note;
  final ReminderPlace? place;
  final String? search;
  final ReminderReach? reach;
  final bool alarm;

  @override
  State<_ReminderSheet> createState() => _ReminderSheetState();
}

class _ReminderSheetState extends State<_ReminderSheet> {
  final _note = TextEditingController();
  final _search = TextEditingController();
  final _places = PlacesClient.shared;
  String _session = const Uuid().v4();
  Timer? _debounce;
  List<PlaceSuggestion> _found = const [];
  List<ReminderPlace> _trip = const [];
  ReminderPlace? _place;
  ReminderReach _reach = ReminderReach.place;
  bool _alarm = false;
  bool _repeat = false;
  bool _busy = false;
  bool _locating = false;

  @override
  void initState() {
    super.initState();
    final e = widget.editing;
    if (e != null) {
      _note.text = e.note;
      _place = ReminderPlace(e.place, e.lat, e.lon);
      _reach = e.reach;
      _alarm = e.alarm;
      _repeat = e.repeat;
    } else {
      _note.text = widget.note ?? '';
      final p = widget.place;
      if (p != null) _setPlace(p);
      if (widget.reach != null) _reach = widget.reach!;
      _alarm = widget.alarm;
    }
    _search.addListener(_onQuery);
    if (_place == null && (widget.search ?? '').isNotEmpty) _search.text = widget.search!; // searches at once
    unawaited(_loadTrip());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _note.dispose();
    _search.dispose();
    super.dispose();
  }

  void _setPlace(ReminderPlace p) {
    _place = p;
    _reach = p.city ? ReminderReach.city : ReminderReach.place;
  }

  Future<void> _loadTrip() async {
    try {
      final db = DatabaseService();
      final user = await db.getUserProfile();
      if (user?.id == null) return;
      final dests = await db.getDestinations(user!.id!);
      final out = <ReminderPlace>[];
      for (final d in dests) {
        final lat = (d['latitude'] as num?)?.toDouble();
        final lon = (d['longitude'] as num?)?.toDouble();
        final name = '${d['name'] ?? ''}'.trim();
        if (lat == null || lon == null || name.isEmpty || (lat == 0 && lon == 0)) continue;
        if (out.any((o) => o.name == name)) continue;
        final city = d['is_ai_suggestion'] != true && (d['city'] == null || d['city'] == name);
        out.add(ReminderPlace(name, lat, lon, city: city));
      }
      if (mounted) setState(() => _trip = out.take(8).toList());
    } catch (e) {
      debugPrint('[reminders] trip places: $e');
    }
  }

  void _onQuery() {
    _debounce?.cancel();
    final q = _search.text.trim();
    if (q.length < 2) {
      if (_found.isNotEmpty) setState(() => _found = const []);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      try {
        final r = await _places.autocomplete(q, sessionToken: _session);
        if (mounted && _search.text.trim() == q) setState(() => _found = r.take(5).toList());
      } catch (_) {
        if (mounted) setState(() => _found = const []);
      }
    });
  }

  Future<void> _pick(PlaceSuggestion s) async {
    setState(() => _busy = true);
    try {
      final d = await _places.details(s.placeId, sessionToken: _session);
      _session = const Uuid().v4();
      if (d == null || !mounted) return;
      final isCity = d.city != null && d.city!.toLowerCase() == d.name.toLowerCase();
      setState(() {
        _setPlace(ReminderPlace(d.name.isNotEmpty ? d.name : s.primaryText, d.latitude, d.longitude, city: isCity));
        _found = const [];
        _search.clear();
      });
      FocusScope.of(context).unfocus();
    } catch (_) {
      _snack('That place did not load. Check your connection.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _here() async {
    setState(() => _locating = true);
    try {
      final p = await LocationService.instance.precise();
      if (!mounted) return;
      if (p == null) {
        _snack('Saarthi could not find where you are. Turn on Location and try again.');
      } else {
        setState(() => _setPlace(ReminderPlace('Where I am now', p.lat, p.lon)));
      }
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  void _snack(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _save() async {
    final p = _place;
    if (p == null) return;
    setState(() => _busy = true);
    final r = PlaceReminder(
      id: widget.editing?.id ?? const Uuid().v4(),
      note: _note.text.trim(),
      place: p.name,
      lat: p.lat,
      lon: p.lon,
      radiusM: _reach.radiusM,
      alarm: _alarm,
      repeat: _repeat,
      createdAtMs: widget.editing?.createdAtMs ?? DateTime.now().millisecondsSinceEpoch,
    );
    try {
      final ok = await PlaceReminders.instance.save(r);
      if (!ok) {
        _snack('You have ${PlaceReminders.max} reminders. Remove one to add another.');
        return;
      }
      // Android watches places only with location allowed all the time: ask now, in context.
      if (!PlaceReminders.instance.state.value.permitted) {
        try {
          await permissions.fix(Feature.guardian, Need.backgroundLocation);
        } catch (_) {}
        await PlaceReminders.instance.rewatch();
      }
      HapticFeedback.mediumImpact();
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      _snack('The reminder was not saved. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final p = _place;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.editing == null ? 'Remind me there' : 'Change reminder',
              style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _note,
              autofocus: widget.editing == null && (widget.note ?? '').isEmpty,
              maxLength: 140,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: 'What to remember',
                hintText: 'Buy tea for home',
                prefixIcon: const Icon(Iconsax.note_text, size: 20),
                border: OutlineInputBorder(borderRadius: AppRadii.lgAll),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            _Label(icon: Iconsax.location, text: 'Where'),
            const SizedBox(height: AppSpacing.sm),
            if (p != null)
              Container(
                padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.xs, AppSpacing.sm),
                decoration: BoxDecoration(
                  color: _teal.withValues(alpha: 0.10),
                  borderRadius: AppRadii.lgAll,
                  border: Border.all(color: _teal.withValues(alpha: 0.5)),
                ),
                child: Row(
                  children: [
                    const IconDisc(Iconsax.location_tick, color: _teal, size: 36),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Text(
                        p.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Change place',
                      icon: const Icon(Iconsax.edit_2, size: 20),
                      onPressed: () => setState(() => _place = null),
                    ),
                  ],
                ),
              )
            else ...[
              TextField(
                controller: _search,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: 'Search a place or city',
                  prefixIcon: const Icon(Iconsax.search_normal_1, size: 20),
                  suffixIcon: _busy
                      ? const Padding(
                          padding: EdgeInsets.all(14),
                          child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                        )
                      : null,
                  border: OutlineInputBorder(borderRadius: AppRadii.lgAll),
                ),
              ),
              for (final s in _found)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Iconsax.location_add, size: 20),
                  title: Text(s.primaryText, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: s.secondaryText.isEmpty
                      ? null
                      : Text(s.secondaryText, maxLines: 1, overflow: TextOverflow.ellipsis),
                  onTap: () => _pick(s),
                ),
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  ActionChip(
                    avatar: _locating
                        ? const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Iconsax.gps, size: 16),
                    label: ValueListenableBuilder(
                      valueListenable: LocationService.instance.finding,
                      builder: (context, search, _) =>
                          Text(_locating && search != null ? search.words : 'Where I am now'),
                    ),
                    onPressed: _locating ? null : _here,
                  ),
                  for (final t in _trip)
                    ActionChip(
                      avatar: Icon(t.city ? Iconsax.building_4 : Iconsax.location, size: 16),
                      label: Text(t.name),
                      onPressed: () => setState(() => _setPlace(t)),
                    ),
                ],
              ),
            ],
            const SizedBox(height: AppSpacing.lg),
            _Label(icon: Iconsax.radar_1, text: 'When I am'),
            const SizedBox(height: AppSpacing.sm),
            SegmentedButton<ReminderReach>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: ReminderReach.place, label: Text('At it'), icon: Icon(Iconsax.location, size: 16)),
                ButtonSegment(value: ReminderReach.area, label: Text('1 km'), icon: Icon(Iconsax.radar_1, size: 16)),
                ButtonSegment(value: ReminderReach.city, label: Text('City'), icon: Icon(Iconsax.building_4, size: 16)),
              ],
              selected: {_reach},
              onSelectionChanged: (s) => setState(() => _reach = s.first),
            ),
            const SizedBox(height: AppSpacing.lg),
            Row(
              children: [
                Expanded(
                  child: _Toggle(
                    icon: Iconsax.alarm,
                    title: 'Alarm',
                    detail: _alarm ? 'Rings until Done' : 'A normal notification',
                    on: _alarm,
                    color: _amber,
                    onChanged: (v) => setState(() => _alarm = v),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: _Toggle(
                    icon: Iconsax.repeat,
                    title: 'Every time',
                    detail: _repeat ? 'Each arrival' : 'Once, then done',
                    on: _repeat,
                    color: _teal,
                    onChanged: (v) => setState(() => _repeat = v),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            FilledButton.icon(
              onPressed: p == null || _busy ? null : _save,
              icon: const Icon(Iconsax.tick_circle),
              label: Text(p == null ? 'Pick a place first' : 'Set reminder'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            ),
            const SizedBox(height: AppSpacing.sm),
            PointLine(
              icon: Iconsax.battery_charging,
              text: 'Uses Android\'s low-power place watching, works with Saarthi closed',
              color: scheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Icon(icon, size: 16, color: theme.colorScheme.primary),
        const SizedBox(width: AppSpacing.sm),
        Text(text, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
      ],
    );
  }
}

class _Toggle extends StatelessWidget {
  const _Toggle({
    required this.icon,
    required this.title,
    required this.detail,
    required this.on,
    required this.color,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String detail;
  final bool on;
  final Color color;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      toggled: on,
      button: true,
      label: '$title. $detail',
      excludeSemantics: true,
      child: AnimatedContainer(
        duration: AppMotion.medium,
        decoration: BoxDecoration(
          color: on ? color.withValues(alpha: 0.12) : scheme.surfaceContainerLow,
          borderRadius: AppRadii.lgAll,
          border: Border.all(color: on ? color : scheme.outlineVariant, width: on ? 1.5 : 1),
        ),
        child: InkWell(
          borderRadius: AppRadii.lgAll,
          onTap: () {
            HapticFeedback.selectionClick();
            onChanged(!on);
          },
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(icon, color: on ? color : scheme.onSurfaceVariant, size: 20),
                    const Spacer(),
                    FlushIcon(on ? Iconsax.tick_circle5 : Iconsax.record, size: 18, color: on ? color : scheme.outline),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                Text(
                  detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
