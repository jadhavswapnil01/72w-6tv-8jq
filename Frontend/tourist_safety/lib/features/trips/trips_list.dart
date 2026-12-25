// lib/features/trips/trips_list.dart
//
// Every trip: the one that is on, those to come, and those that are over, which stay readable.
import 'dart:async';

import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/motion.dart';
import '../../core/ui/presentation.dart';
import '../../utils/app_colors.dart';
import '../../widgets/app_feedback.dart';
import '../../widgets/app_page.dart';
import '../../widgets/loading_skeleton.dart';
import '../ai/assistant/assistant_screen.dart';
import 'day_line.dart';
import 'memories_tab.dart';
import 'money_tab.dart';
import 'tickets_tab.dart';
import 'trip_api.dart';
import 'trip_item_sheet.dart';
import 'trip_money.dart';
import 'trip_parts.dart';
import 'trip_plan.dart';
import 'trip_sections.dart';
import 'trip_widgets.dart';

/// Opens the list. The id of the trip on the plan they want to see, or null.
Future<String?> openTrips(BuildContext context) => Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const TripsPage()));

const _failed = 'Could not do that. Check the internet and try again.';

/// Asks for a name and keeps it. Empty: named after its towns again.
Future<bool> nameTrip(BuildContext context, TripBrief t) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final name = await showQuickCard<String>(context, builder: (_) => _NameCard(t));
  if (name == null) return false;
  try {
    await TripApi.instance.nameTrip(t.id, name.isEmpty ? null : name);
    return true;
  } catch (e) {
    debugPrint('[trips] not named: $e');
    if (messenger != null) AppFeedback.showOn(messenger, _failed, kind: FeedbackKind.error);
    return false;
  }
}

/// Puts a trip away, with Undo.
Future<bool> endTrip(BuildContext context, TripBrief t) async {
  final messenger = ScaffoldMessenger.maybeOf(context), api = TripApi.instance;
  void tell(String text, FeedbackKind kind, [SnackBarAction? action]) {
    if (messenger != null)
      AppFeedback.showOn(messenger, text, kind: kind, action: action, duration: action == null ? null : const Duration(seconds: 8));
  }

  try {
    await api.closeTrip(t.id);
  } catch (e) {
    debugPrint('[trips] not ended: $e');
    tell(_failed, FeedbackKind.error);
    return false;
  }
  tell(
    '${t.title} is under your trips now',
    FeedbackKind.success,
    SnackBarAction(label: 'Undo', onPressed: () => unawaited(api.openTrip(t.id).catchError((Object e) => tell(_failed, FeedbackKind.error)))),
  );
  return true;
}

class _NameCard extends StatefulWidget {
  const _NameCard(this.trip);

  final TripBrief trip;

  @override
  State<_NameCard> createState() => _NameCardState();
}

class _NameCardState extends State<_NameCard> {
  late final _name = TextEditingController(text: widget.trip.named ? widget.trip.title : '');

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _keep() => Navigator.pop(context, _name.text.trim());

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text('Name this trip', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
      const SizedBox(height: AppSpacing.md),
      TextField(
        controller: _name,
        autofocus: true,
        maxLength: 60,
        textCapitalization: TextCapitalization.sentences,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _keep(),
        decoration: InputDecoration(
          labelText: 'Name',
          hintText: widget.trip.named ? null : widget.trip.title,
          helperText: 'Empty: named after its towns',
        ),
      ),
      const SizedBox(height: AppSpacing.md),
      SizedBox(
        width: double.infinity,
        child: FilledButton(onPressed: _keep, child: const Text('Keep')),
      ),
    ],
  );
}

class TripsPage extends StatefulWidget {
  const TripsPage({super.key});

  @override
  State<TripsPage> createState() => _TripsPageState();
}

class _TripsPageState extends State<TripsPage> {
  List<TripBrief>? _trips;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    TripApi.instance.changed.addListener(_load);
    unawaited(_load());
  }

  @override
  void dispose() {
    TripApi.instance.changed.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    if (_trips == null) {
      // What is on the plan is on the phone; those that are over come from the server.
      final kept = await TripApi.instance.kept();
      if (mounted && _trips == null && kept != null && kept.trips.isNotEmpty) setState(() => _trips = kept.trips);
    }
    try {
      final all = await TripApi.instance.trips();
      if (!mounted) return;
      setState(() {
        _trips = all;
        _failed = false;
      });
    } catch (e) {
      debugPrint('[trips] list: $e');
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _open(TripBrief t) async {
    if (!t.closed) return Navigator.pop(context, t.id);
    final back = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => PastTripPage(trip: t)));
    if (!mounted || back == null) return;
    if (back) return Navigator.pop(context, t.id);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final all = _trips, day = dayMeant(DateTime.now());
    final open = [
      for (final t in all ?? const <TripBrief>[])
        if (!t.closed) t,
    ];
    final on = [
      for (final t in open)
        if (t.isOn(day)) t,
    ];
    final over = [
      for (final t in open.reversed)
        if (!t.isOn(day) && (t.to?.isBefore(day) ?? false)) t,
      ...?all?.where((t) => t.closed),
    ];
    final coming = [
      for (final t in open)
        if (!on.contains(t) && !over.contains(t)) t,
    ];
    var order = 0;
    List<Widget> part(String title, List<TripBrief> trips) => [
      if (trips.isNotEmpty) PartTitle(title),
      for (final t in trips)
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.sm),
          child: Entrance(
            order: order++,
            child: _TripTile(trip: t, day: day, onTap: () => unawaited(_open(t))),
          ),
        ),
    ];
    return AppPage.list(
      title: 'Your trips',
      onRefresh: _load,
      children: [
        if (_failed) const PointLine(icon: Iconsax.cloud_cross, text: 'No connection: trips that are over show once it is back'),
        if (all == null && !_failed)
          LoadingSkeleton(
            child: Column(
              children: [
                for (var i = 0; i < 3; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                    child: _TripTile(
                      trip: TripBrief(id: '$i', title: 'A trip to the hills', from: day, to: day, visits: 6),
                      day: day,
                    ),
                  ),
              ],
            ),
          )
        else if (all != null && all.isEmpty)
          const PointLine(icon: Iconsax.routing_2, text: 'No trips yet'),
        ...part('Now', on),
        ...part('To come', coming),
        ...part('Over', over),
      ],
    );
  }
}

class _TripTile extends StatelessWidget {
  const _TripTile({required this.trip, required this.day, this.onTap});

  final TripBrief trip;
  final DateTime day;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = trip, on = t.isOn(day), over = t.closed || (t.to?.isBefore(day) ?? false);
    final from = t.from, to = t.to ?? t.from, owed = over && TripMoney.instance.of(t.id).settle.isNotEmpty;
    final number = on
        ? 'Day ${daysBetween(from!, day) + 1} of ${t.days}'
        : from == null
        ? 'No dates yet'
        : over
        ? '${t.days} ${t.days == 1 ? 'day' : 'days'}'
        : switch (daysBetween(day, from)) {
            1 => 'Tomorrow',
            final n => 'In $n days',
          };
    return TripCard(
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Row(
            children: [
              IconDisc(
                on ? Iconsax.routing_2 : (over ? Iconsax.flag : Iconsax.calendar_1),
                size: 42,
                color: over ? AppColors.textSecondary : AppColors.primary,
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 15.5, height: 1.3, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                    ),
                    if (from != null)
                      Text(
                        from == to ? dayText(from) : '${dayText(from)} to ${dayText(to!)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, height: 1.4, color: AppColors.textSecondary),
                      ),
                    Text(
                      [
                        number,
                        if (t.visits > 0)
                          over && t.done > 0 ? '${t.done} of ${t.visits} places' : '${t.visits} ${t.visits == 1 ? 'place' : 'places'}',
                      ].join('  ·  '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.4,
                        fontWeight: FontWeight.w600,
                        color: on ? AppColors.primary : AppColors.textSecondary,
                      ),
                    ),
                    if (owed)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: TripChip('Not settled yet', icon: Icons.handshake_outlined, color: AppColors.warningText),
                      ),
                  ],
                ),
              ),
              Icon(Iconsax.arrow_right_3, size: 16, color: AppColors.textSecondary),
            ],
          ),
        ),
      ),
    );
  }
}

/// A trip that is over, day by day. Pops true when it was put back on the plan, false when it was deleted.
class PastTripPage extends StatefulWidget {
  const PastTripPage({super.key, required this.trip});

  final TripBrief trip;

  @override
  State<PastTripPage> createState() => _PastTripPageState();
}

class _PastTripPageState extends State<PastTripPage> {
  TripView? _view;
  bool _failed = false, _busy = false;
  TripPart _part = TripPart.memories;

  TripBrief get _trip => _view?.trips.firstOrNull ?? widget.trip;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final v = await TripApi.instance.past(widget.trip.id);
      if (!mounted) return;
      setState(() {
        _view = v;
        _failed = false;
      });
    } catch (e) {
      debugPrint('[trips] one: $e');
      if (mounted) setState(() => _failed = _view == null);
    }
  }

  Future<void> _do(Future<void> Function() work, {required bool? then}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await work();
      if (mounted) Navigator.pop(context, then);
    } catch (e) {
      debugPrint('[trips] $e');
      if (mounted) {
        setState(() => _busy = false);
        AppFeedback.show(context, 'Could not do that. Check the internet and try again.', kind: FeedbackKind.error);
      }
    }
  }

  void _again() {
    final pages = Navigator.of(context);
    AssistantScreen.ask(context, 'Plan a trip like my last one to ${_trip.title}, with new places');
    pages.popUntil((r) => r.settings is Page); // the chat is behind the pages opened by hand
  }

  Future<void> _delete() async {
    final ok = await confirmAction(
      context,
      title: 'Delete this trip?',
      message: 'Its days, times and places are gone for good.',
      confirmLabel: 'Delete',
      destructive: true,
      icon: Iconsax.trash,
    );
    if (ok) await _do(() => TripApi.instance.dropTrip(widget.trip.id), then: false);
  }

  Future<void> _name() async {
    if (await nameTrip(context, _trip) && mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final v = _view, t = _trip, now = DateTime.now();
    final s = v == null ? null : sectionsOf(v.plan.items, now), items = v?.plan.items ?? const <TripItem>[];
    void open(TripItem it) => unawaited(
      showQuickCard<void>(
        context,
        builder: (_) => TripItemSheet(item: it, suggestions: const [], readOnly: true),
      ),
    );
    return AppPage.list(
      title: t.title,
      actions: [IconButton(tooltip: 'Name this trip', onPressed: v == null || _busy ? null : _name, icon: const Icon(Iconsax.edit_2))],
      children: [
        if (_failed) ...[
          const PointLine(icon: Iconsax.cloud_cross, text: 'This trip could not be loaded'),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.tonal(onPressed: _load, child: const Text('Try again')),
          ),
        ],
        if (v != null) ...[
          ValueListenableBuilder(
            valueListenable: TripMoney.instance.purses,
            builder: (_, all, _) => TripPartsRow(
              parts: [TripPart.memories, TripPart.tickets, if (TripMoney.instance.served) TripPart.money],
              at: _part,
              look: {if (all[widget.trip.id]?.settle.isNotEmpty ?? false) TripPart.money},
              onPick: (p) => setState(() => _part = p),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          EntranceScope(
            key: ValueKey(_part),
            child: switch (_part) {
              TripPart.tickets => TicketsPart(items: items, rail: v.rail, now: now, onOpen: open),
              TripPart.money => MoneyPart(trip: widget.trip.id, title: t.title, items: items, today: s!.day),
              _ => MemoriesPart(days: [...s!.earlier.reversed, if (s.today.isNotEmpty) (s.day, s.today)], today: s.day, now: now, onOpen: open, trip: t.id, name: t.named ? t.title : null),
            },
          ),
          const SizedBox(height: AppSpacing.lg),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              FilledButton.icon(
                onPressed: _busy ? null : _again,
                icon: const Icon(Iconsax.magic_star, size: 16),
                label: const Text('Plan one like it'),
              ),
              // What is over by its days would leave the plan again at once.
              if (t.to != null && !t.to!.isBefore(s!.day))
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _do(() => TripApi.instance.openTrip(widget.trip.id), then: true),
                  icon: const Icon(Iconsax.undo, size: 16),
                  label: const Text('Back on the plan'),
                ),
              TextButton.icon(
                onPressed: _busy ? null : _delete,
                style: TextButton.styleFrom(foregroundColor: AppColors.errorText),
                icon: const Icon(Iconsax.trash, size: 16),
                label: const Text('Delete'),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
