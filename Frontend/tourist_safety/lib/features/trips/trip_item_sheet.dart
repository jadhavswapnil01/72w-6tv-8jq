// lib/features/trips/trip_item_sheet.dart
import 'dart:async';

import 'package:geolocator/geolocator.dart' show Geolocator;
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/presentation.dart';
import '../../utils/app_colors.dart';
import '../flex/maker_scope.dart';
import '../flex/telling.dart';
import '../map/way_on_map.dart';
import '../photo_ideas/ideas_sheet.dart';
import '../../widgets/app_feedback.dart';
import '../reminders/place_reminders.dart' show PlaceReminder, PlaceReminders, ReminderReach;
import '../reminders/reminders_screen.dart' show ReminderPlace, showReminderSheet;
import 'money.dart' show rupees;
import 'rail.dart';
import 'rail_card.dart';
import 'trip_day.dart';
import 'trip_next_up.dart';
import 'trip_plan.dart';
import 'trip_widgets.dart';

/// The way to [spot], on our own map.
void wayTo(BuildContext context, TripSpot spot) =>
    WayOnMap.show(context, spot.name, lat: spot.lat, lng: spot.lng, googleId: spot.gplace, address: spot.address, city: spot.city);

/// An alarm shortly before the train or the bus reaches where they get off.
Future<void> wakeBefore(BuildContext context, TripItem leg) async {
  final set = wakes(leg);
  final saved = await showReminderSheet(
    context,
    editing: set,
    note: set == null ? 'Get off at ${leg.to!.name}' : null,
    place: set == null ? ReminderPlace(leg.to!.name, leg.to!.lat!, leg.to!.lng!, city: true) : null,
    reach: set == null ? ReminderReach.city : null,
    alarm: true,
  );
  if (saved && context.mounted) AppFeedback.show(context, 'Alarm on. It rings before ${leg.to!.city ?? leg.to!.name}');
}

/// The alarm that wakes them before they get off, when one is set.
PlaceReminder? wakes(TripItem leg) {
  final to = leg.to;
  if (to == null || !to.placed) return null;
  return PlaceReminders.instance.state.value.reminders
      .where((r) => r.alarm && r.lastFiredMs == 0 && Geolocator.distanceBetween(r.lat, r.lon, to.lat!, to.lng!) < 1500)
      .firstOrNull;
}

/// An item's details, its suggestions and what can be done with it.
class TripItemSheet extends StatefulWidget {
  const TripItemSheet({super.key, required this.item, required this.suggestions, this.rail, this.readOnly = false});

  final TripItem item;
  final List<TripSuggestion> suggestions;

  /// Its train ticket, while the journey is ahead.
  final RailTicket? rail;

  /// Of a trip that is over: to look at, not to change.
  final bool readOnly;

  @override
  State<TripItemSheet> createState() => _TripItemSheetState();
}

class _TripItemSheetState extends State<TripItemSheet> {
  late TripItem _item = widget.item;
  late RailTicket? _rail = widget.rail;

  /// Still to get off: a train or a bus that has not arrived.
  bool get _rides {
    final it = _item, end = itemEnd(it);
    return (it.mode == TravelMode.train || it.mode == TravelMode.bus) && (it.to?.placed ?? false) && end != null && end.isAfter(DateTime.now());
  }

  @override
  Widget build(BuildContext context) {
    final item = _item, spot = item.spot;
    // The ticket below says it better than its hint.
    bool said(TripSuggestion s) => _rail != null && s.kind == 'ticket';
    final suggestions = widget.suggestions;
    final a = clockText(item.actualStart), b = clockText(item.actualEnd);
    final rows = <Glance>[
      if (item.mark case final mark?)
        Glance(markIcon(mark), item.by == 'saarthi' ? 'Noticed by Saarthi' : 'Marked by you', [
          switch (mark) { TripMark.done => 'Done', TripMark.skipped => 'Skipped', TripMark.missed => 'Missed' },
          if (a.isNotEmpty && b.isNotEmpty) '$a to $b' else if (b.isNotEmpty) 'at $b',
        ].join('\n'), wide: true),
      if (item.kind == ItemKind.travel) ...[
        Glance(Iconsax.export_1, 'Leaves', [whenText(item.start), ?item.from?.name].where((x) => x.isNotEmpty).join('\n'),
            wide: true),
        Glance(Iconsax.import_1, 'Arrives', [whenText(item.end), ?item.to?.name].where((x) => x.isNotEmpty).join('\n'),
            wide: true),
        if (item.mode != null) Glance(item.mode!.icon, 'Travel by', item.mode!.label),
        if (durationText(item.start, item.end) != null) Glance(Icons.timelapse_rounded, 'Takes', durationText(item.start, item.end)!),
      ] else ...[
        if (item.start != null)
          Glance(Iconsax.calendar_1, item.kind == ItemKind.stay ? 'Check-in' : 'When', whenText(item.start), wide: true),
        if (item.end != null)
          Glance(Iconsax.calendar_tick, item.kind == ItemKind.stay ? 'Check-out' : 'Until', whenText(item.end), wide: true),
      ],
      if (item.seat != null) Glance(Icons.event_seat_outlined, 'Seat', item.seat!),
      if (item.ref != null) Glance(Icons.confirmation_number_outlined, 'Booking', item.ref!),
      if (item.price != null) Glance(Iconsax.receipt_1, 'Price', rupees(item.price!)),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            IconDisc(item.icon, color: kindColor(item.kind), size: 44),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Text(item.label, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, height: 1.25)),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        if (rows.isNotEmpty) GlanceGrid(rows),
        if (item.notes != null && item.notes!.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.md),
          InlineExpand(text: item.notes!, collapsedLines: 3),
        ],
        if (_rail != null) ...[
          const SizedBox(height: AppSpacing.md),
          RailCard(
            item: item,
            ticket: _rail!,
            onChanged: (v) => setState(() {
              _item = v.plan.items.where((i) => i.id == item.id).firstOrNull ?? item;
              _rail = v.rail[item.id] ?? _rail;
            }),
          ),
        ],
        if (suggestions.any((s) => !said(s))) ...[
          const SizedBox(height: AppSpacing.md),
          for (final (i, s) in suggestions.indexed)
            if (!said(s)) SuggestionRow(s: s, onTap: () => Navigator.pop(context, 's:$i')),
        ],
        const SizedBox(height: AppSpacing.lg),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            if (widget.readOnly)
              ...const []
            else if (item.mark != null)
              FilledButton.tonalIcon(
                onPressed: () => Navigator.pop(context, 'm:open'),
                icon: const Icon(Iconsax.undo, size: 16),
                label: const Text('Open again'),
              )
            else if (canMark(item, DateTime.now())) ...[
              FilledButton.icon(
                onPressed: () => Navigator.pop(context, 'm:done'),
                icon: const Icon(Iconsax.tick_circle, size: 16),
                label: const Text('Done'),
              ),
              FilledButton.tonalIcon(
                onPressed: () => Navigator.pop(context, 'm:skipped'),
                icon: const Icon(Iconsax.next, size: 16),
                label: const Text('Skip'),
              ),
            ],
            if (!widget.readOnly && item.mark == null && !keepsTime(item))
              FilledButton.tonalIcon(
                onPressed: () => Navigator.pop(context, 'move'),
                icon: const Icon(Iconsax.calendar_1, size: 16),
                label: const Text('Move'),
              ),
            if (!widget.readOnly)
              FilledButton.tonalIcon(
              onPressed: () => Navigator.pop(context, 'edit'),
              icon: const Icon(Iconsax.edit_2, size: 16),
              label: const Text('Change'),
            ),
            // Before and while they are there: what to photograph, for the hour of the plan.
            if (!widget.readOnly && item.mark == null && item.kind != ItemKind.stay && item.start != null && !isOver(item, DateTime.now()))
              FilledButton.tonalIcon(
                onPressed: () => unawaited(showPhotoIdeas(context, item)),
                icon: const Icon(Iconsax.camera, size: 16),
                label: const Text('Photo ideas'),
              ),
            // Only once they have left it: a picture says where somebody is.
            if (item.kind == ItemKind.visit && item.mark != TripMark.skipped && item.mark != TripMark.missed && isOver(item, DateTime.now()))
              FilledButton.tonalIcon(
                onPressed: () {
                  Navigator.pop(context);
                  unawaited(context.push(Routes.flex, extra: MakerArgs([Scope(item.label, Telling.place(item))])));
                },
                icon: const Icon(Iconsax.gallery, size: 16),
                label: const Text('Story or post'),
              ),
            if (spot?.placeId != null && spot?.cityId != null)
              FilledButton.tonalIcon(
                onPressed: () {
                  Navigator.pop(context);
                  context.push(Routes.guidePlace(spot!.cityId!, spot.placeId!));
                },
                icon: const Icon(Iconsax.book_1, size: 16),
                label: const Text('In the guide'),
              ),
            if (spot != null && spot.placed)
              OutlinedButton.icon(
                onPressed: () => wayTo(context, spot),
                icon: const Icon(Iconsax.direct_right, size: 16),
                label: const Text('Directions'),
              ),
            if (_rides)
              OutlinedButton.icon(
                onPressed: () => unawaited(wakeBefore(context, item)),
                icon: const Icon(Icons.alarm_rounded, size: 16),
                label: const Text('Wake me before'),
              ),
            if (!widget.readOnly)
              TextButton.icon(
              onPressed: () => Navigator.pop(context, 'remove'),
              style: TextButton.styleFrom(foregroundColor: AppColors.errorText),
              icon: const Icon(Iconsax.trash, size: 16),
              label: const Text('Remove'),
            ),
          ],
        ),
      ],
    );
  }
}
