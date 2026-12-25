import 'dart:async';

import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saarthi_core/saarthi_core.dart';

import '../../app/theme/tokens.dart';
import '../../core/places/places_client.dart' as gp;
import '../../core/places/point_name.dart';
import '../../core/ui/glance.dart';
import '../../utils/app_colors.dart';
import '../ai/assistant/chat_cards.dart' show cardIcon;
import '../guide/city_pack.dart';
import 'trip_api.dart';
import 'trip_plan.dart';
import 'trip_towns.dart';
import 'trip_widgets.dart';

/// Opens the editor filled with [seed] and keeps what comes back in the trip; null when nothing was added.
Future<TripItem?> addToTripByHand(BuildContext context, {TripItem? seed, ItemKind? kind}) async {
  final api = TripApi.instance;
  final messenger = ScaffoldMessenger.maybeOf(context);
  void tell(String text) => messenger?.showSnackBar(SnackBar(content: Text(text)));
  final TripView view;
  try {
    view = await api.get();
  } catch (e) {
    debugPrint('[trips] add by hand: $e');
    tell('Your trip could not be loaded. Check the internet and try again.');
    return null;
  }
  if (!context.mounted) return null;
  final item = await Navigator.of(context).push<TripItem>(
    MaterialPageRoute(builder: (_) => TripItemEditor(kind: kind, seed: seed, plan: view.plan), fullscreenDialog: true),
  );
  if (item == null) return null;
  Future<TripView> keep(TripPlan plan) => api.save(plan.withItems([...plan.items, item]), rev: plan.rev);
  try {
    TripView saved;
    try {
      saved = await keep(view.plan);
    } on TripConflict {
      // It changed while the editor was open: the new item goes onto the trip as it is now.
      saved = await keep((await api.get()).plan);
    }
    tell(saved.missing.isEmpty ? 'Added to your trip' : 'Added. Not on the map yet: ${saved.missing.join(', ')}');
    return item;
  } catch (e) {
    debugPrint('[trips] add by hand: $e');
    tell('Could not save. Check the internet and try again.');
    return null;
  }
}

/// Adds or changes one leg, stay or visit by hand. Returns the item (with its id kept), or null.
class TripItemEditor extends StatefulWidget {
  const TripItemEditor({super.key, this.item, this.kind, this.seed, required this.plan});

  final TripItem? item;
  final ItemKind? kind;

  /// Prefilled values for a new item (a stay for the nights a suggestion found empty).
  final TripItem? seed;
  final TripPlan plan;

  @override
  State<TripItemEditor> createState() => _TripItemEditorState();
}

class _TripItemEditorState extends State<TripItemEditor> {
  late ItemKind _kind;
  TravelMode _mode = TravelMode.train;
  TripSpot? _from, _to, _place;
  DateTime? _startDay, _endDay;
  TimeOfDay? _startTime, _endTime;
  String? _status;
  final _carrier = TextEditingController();
  final _number = TextEditingController();
  final _seat = TextEditingController();
  final _ref = TextEditingController();
  final _notes = TextEditingController();
  final _price = TextEditingController();
  String? _problem;

  /// The day is theirs, not one the form began with.
  bool _daySaid = false;

  /// The next day was put in for them, as it arrives at an earlier clock than it leaves.
  bool _nextDay = false;

  @override
  void initState() {
    super.initState();
    final it = widget.item ?? widget.seed;
    _kind = widget.item?.kind ?? widget.kind ?? widget.seed?.kind ?? ItemKind.visit;
    if (it != null) {
      _mode = it.mode ?? _mode;
      _from = it.from;
      _to = it.to;
      _place = (it.place?.name.isEmpty ?? true) ? null : it.place;
      final (sd, st) = _split(it.start);
      final (ed, et) = _split(it.end);
      _startDay = sd;
      _startTime = st;
      _endDay = ed;
      _endTime = et;
      _status = it.status;
      _carrier.text = it.carrier ?? '';
      _number.text = it.number ?? '';
      _seat.text = it.seat ?? '';
      _ref.text = it.ref ?? '';
      _notes.text = it.notes ?? '';
      _price.text = it.price == null ? '' : '${(it.price! / 100).round()}';
    }
    _daySaid = _startDay != null;
    if (_startDay == null && widget.item == null) {
      // The day after the last dated thing on the trip, else today.
      final last = widget.plan.items.map((i) => tripDay(i.end) ?? tripDay(i.start)).whereType<DateTime>().fold<DateTime?>(
        null,
        (a, b) => a == null || b.isAfter(a) ? b : a,
      );
      _startDay = last ?? DateUtils.dateOnly(DateTime.now());
    }
    if (_kind == ItemKind.stay && widget.item == null && _startDay != null) _endDay ??= _plus(_startDay!, 1);
  }

  @override
  void dispose() {
    for (final c in [_carrier, _number, _seat, _ref, _notes, _price]) {
      c.dispose();
    }
    super.dispose();
  }

  (DateTime?, TimeOfDay?) _split(String? v) {
    final t = tripTime(v);
    if (t == null) return (null, null);
    return (DateTime(t.year, t.month, t.day), hasClock(v) ? TimeOfDay(hour: t.hour, minute: t.minute) : null);
  }

  String? _join(DateTime? d, TimeOfDay? t) {
    if (d == null) return null;
    if (t == null) return wireDay(d);
    return wireTime(DateTime(d.year, d.month, d.day, t.hour, t.minute));
  }

  String? _text(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();

  static DateTime _plus(DateTime d, int days) => DateTime(d.year, d.month, d.day + days);

  static int _days(DateTime a, DateTime b) => DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;

  static int _minutes(TimeOfDay t) => t.hour * 60 + t.minute;

  static TimeOfDay _clock(int minutes) => TimeOfDay(hour: minutes ~/ 60 % 24, minute: minutes % 60);

  /// Arriving at an earlier clock than leaving means the next day, until they say otherwise.
  void _settleNight() {
    final (d, s, e) = (_startDay, _startTime, _endTime);
    if (_kind == ItemKind.stay || d == null || s == null || e == null) return;
    final earlier = _minutes(e) < _minutes(s);
    final last = _endDay ?? d;
    if (earlier && DateUtils.isSameDay(last, d)) {
      _endDay = _plus(d, 1);
      _nextDay = true;
    } else if (!earlier && _nextDay && _days(d, last) == 1) {
      _endDay = d;
      _nextDay = false;
    }
  }

  /// Where the clock opens: a stay's usual hours, else about when this way ends at the pace of its kind.
  TimeOfDay _likely(bool start) {
    if (_kind == ItemKind.stay) return TimeOfDay(hour: start ? 13 : 11, minute: 0);
    final s = _startTime;
    if (start) return const TimeOfDay(hour: 9, minute: 0);
    if (s == null) return const TimeOfDay(hour: 12, minute: 0);
    if (_kind == ItemKind.visit) return _clock(_minutes(s) + 90);
    final (a, b) = (_from, _to);
    final km = a != null && b != null && a.placed && b.placed ? distanceKm(a.lat!, a.lng!, b.lat!, b.lng!) * 1.25 : 60.0;
    final hours = switch (_mode) {
      TravelMode.flight => 1 + km / 700,
      TravelMode.train => km / 50,
      TravelMode.walk => km / 4.5,
      _ => km / 38,
    };
    return _clock(_minutes(s) + (hours * 12).round() * 5);
  }

  /// What the times say wrongly, or null.
  String? get _mixedUp {
    final (d, e) = (_startDay, _endDay ?? _startDay);
    if (d == null || e == null) return null;
    final days = _days(d, e);
    if (_kind == ItemKind.stay) return _endDay != null && days < 1 ? 'Check-out comes after check-in. Which day do you leave?' : null;
    final (s, t) = (_startTime, _endTime);
    if (days > 0 || (days == 0 && (s == null || t == null || _minutes(t) >= _minutes(s)))) return null;
    return _kind == ItemKind.travel ? 'It arrives before it leaves. Check the day and the time.' : 'It ends before it begins. Check the time.';
  }

  void _save() {
    final needs = switch (_kind) {
      ItemKind.travel => _to == null ? 'Where does it go to?' : _mixedUp,
      _ => _place == null ? 'Which place?' : _mixedUp,
    };
    if (needs != null) {
      setState(() => _problem = needs);
      return;
    }
    final start = _join(_startDay, _startTime);
    var end = _join(_endDay ?? (_endTime != null ? _startDay : null), _endTime);
    if (_kind == ItemKind.visit && _endTime == null) end = null;
    final old = widget.item;
    final item = TripItem(
      id: old?.id ?? '',
      kind: _kind,
      // Its own name stays while it is still the same place.
      title: old != null && old.kind == _kind && identical(_kind == ItemKind.travel ? _to : _place, old.spot) ? old.title : null,
      mode: _kind == ItemKind.travel ? _mode : null,
      from: _kind == ItemKind.travel ? _from : null,
      to: _kind == ItemKind.travel ? _to : null,
      place: _kind == ItemKind.travel ? null : _place,
      start: start,
      end: end,
      carrier: _text(_carrier),
      number: _text(_number),
      seat: _text(_seat),
      ref: _text(_ref),
      status: _kind == ItemKind.travel ? _status : null,
      notes: _text(_notes),
      price: switch (int.tryParse(_price.text.replaceAll(RegExp(r'[^0-9]'), ''))) {
        final int rupees when rupees > 0 => old?.price != null && (old!.price! / 100).round() == rupees ? old.price : rupees * 100,
        _ => null,
      },
      source: old?.source ?? 'manual',
      locked: old?.locked ?? false,
      mark: old?.mark,
      actualStart: old?.actualStart,
      actualEnd: old?.actualEnd,
      by: old?.by,
    );
    Navigator.pop(context, item);
  }

  Future<void> _pickSpot(String role, ValueChanged<TripSpot> set, {TripSpot? current}) async {
    final spot = await Navigator.of(context).push<TripSpot>(
      MaterialPageRoute(builder: (_) => SpotPicker(role: role, initial: current), fullscreenDialog: true),
    );
    if (spot != null) setState(() => set(spot));
  }

  /// The place of a visit or a stay. Until they say a day, it goes to the one on which the trip is there.
  void _setPlace(TripSpot s) {
    _place = s;
    _problem = null;
    if (_daySaid || widget.item != null) return;
    final day = dayAround(widget.plan, s, from: DateUtils.dateOnly(DateTime.now())), was = _startDay;
    if (day == null) return;
    if (_endDay != null && was != null) _endDay = _plus(_endDay!, _days(was, day));
    _startDay = day;
  }

  /// Whether the day fits the place, in a line under it.
  Widget? _fits() {
    final (s, d) = (_place, _startDay);
    if (s == null || d == null) return null;
    final others = widget.plan.withItems([
      for (final i in widget.plan.items)
        if (i.id != widget.item?.id) i,
    ]);
    if (awayFrom(others, s, d) case final a?) {
      return _Hint(icon: Iconsax.location_cross, text: 'You are in ${a.town} on ${dayText(d)}, ${a.km} km away', warn: true);
    }
    final town = townsOn(others, d).where((t) => t.placed && s.placed && distanceKm(t.lat!, t.lng!, s.lat!, s.lng!) <= 60).map(townName).nonNulls.firstOrNull;
    return town == null ? null : _Hint(icon: Iconsax.tick_circle, text: 'You are in $town that day');
  }

  Future<void> _pickDay(bool start) async {
    final now = DateUtils.dateOnly(DateTime.now());
    final trip = widget.plan.items.map((i) => tripDay(i.start)).whereType<DateTime>().fold<DateTime?>(null, (a, b) => a == null || b.isBefore(a) ? b : a);
    final cur = (start ? _startDay : _endDay) ?? _startDay ?? (trip != null && trip.isAfter(now) ? trip : now);
    final d = await showDatePicker(
      context: context,
      initialDate: cur,
      firstDate: now.subtract(const Duration(days: 365)),
      lastDate: now.add(const Duration(days: 730)),
    );
    if (d == null) return;
    setState(() {
      if (start) {
        // The end moves along: a stay keeps its nights, a journey its length.
        final was = _startDay;
        if (_endDay != null) _endDay = was == null ? (_endDay!.isBefore(d) ? d : _endDay) : _plus(_endDay!, _days(was, d));
        _startDay = d;
        _daySaid = true;
        if (_kind == ItemKind.stay && _endDay != null && _days(d, _endDay!) < 1) _endDay = _plus(d, 1);
        _settleNight();
      } else {
        _endDay = d;
        _nextDay = false;
      }
      _problem = null;
    });
  }

  Future<void> _pickTime(bool start) async {
    final t = await showTimePicker(
      context: context,
      initialTime: (start ? _startTime : _endTime) ?? _likely(start),
    );
    if (t == null) return;
    setState(() {
      start ? _startTime = t : _endTime = t;
      _settleNight();
      _problem = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isNew = widget.item == null;
    final title = switch (_kind) {
      ItemKind.travel => isNew ? 'Add a journey' : 'Change the journey',
      ItemKind.stay => isNew ? 'Add a stay' : 'Change the stay',
      ItemKind.visit => isNew ? 'Add a place' : 'Change the place',
    };
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text(title),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.sm),
            child: FilledButton(onPressed: _save, child: Text(isNew ? 'Add' : 'Save')),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, 48),
        children: [
          if (_problem != null)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.md),
              child: PointLine(icon: Iconsax.info_circle, text: _problem!, color: AppColors.errorText),
            ),
          ...switch (_kind) {
            ItemKind.travel => _travel(),
            ItemKind.stay => _stay(),
            ItemKind.visit => _visit(),
          },
          const SizedBox(height: AppSpacing.lg),
          _Label('Notes'),
          TextField(
            controller: _notes,
            maxLines: 3,
            minLines: 1,
            maxLength: 300,
            decoration: InputDecoration(
              hintText: switch (_kind) {
                ItemKind.travel => 'Platform, pickup point, who meets you',
                ItemKind.stay => 'Room, how to get there, whom to call',
                ItemKind.visit => 'What to see, what to bring',
              },
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _travel() => [
    _Label('How'),
    Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      children: [
        for (final m in TravelMode.values)
          ChoiceChip(
            avatar: Icon(m.icon, size: 16),
            showCheckmark: false,
            label: Text(m.label),
            selected: _mode == m,
            onSelected: (_) => setState(() => _mode = m),
          ),
      ],
    ),
    const SizedBox(height: AppSpacing.lg),
    _SpotTile(
      label: 'From',
      hint: _mode == TravelMode.train ? 'Station' : (_mode == TravelMode.flight ? 'Airport' : 'Where from'),
      spot: _from,
      icon: Iconsax.export_1,
      onTap: () => _pickSpot(_role, (s) => _from = s, current: _from),
    ),
    const SizedBox(height: AppSpacing.sm),
    _SpotTile(
      label: 'To',
      hint: _mode == TravelMode.train ? 'Station' : (_mode == TravelMode.flight ? 'Airport' : 'Where to'),
      spot: _to,
      icon: Iconsax.import_1,
      onTap: () => _pickSpot(_role, (s) => _to = s, current: _to),
    ),
    const SizedBox(height: AppSpacing.lg),
    _DateTimeRow(
      label: 'Leaves',
      day: _startDay,
      time: _startTime,
      onDay: () => _pickDay(true),
      onTime: () => _pickTime(true),
    ),
    const SizedBox(height: AppSpacing.sm),
    _DateTimeRow(
      label: 'Arrives',
      day: _endDay ?? _startDay,
      time: _endTime,
      onDay: () => _pickDay(false),
      onTime: () => _pickTime(false),
    ),
    if (_nextDay) const _Hint(icon: Iconsax.moon, text: 'Overnight: it arrives the next day'),
    if (_mode.ticketed || _mode == TravelMode.cab) ...[
      const SizedBox(height: AppSpacing.lg),
      _Label('Ticket'),
      Row(
        children: [
          Expanded(
            flex: 3,
            child: TextField(
              controller: _carrier,
              decoration: InputDecoration(
                labelText: switch (_mode) {
                  TravelMode.train => 'Train name',
                  TravelMode.flight => 'Airline',
                  TravelMode.cab => 'Cab company',
                  _ => 'Operator',
                },
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            flex: 2,
            child: TextField(
              controller: _number,
              decoration: InputDecoration(labelText: _mode == TravelMode.flight ? 'Flight no.' : 'Number'),
            ),
          ),
        ],
      ),
      const SizedBox(height: AppSpacing.sm),
      Row(
        children: [
          Expanded(child: TextField(controller: _seat, decoration: const InputDecoration(labelText: 'Class and seat'))),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: TextField(
              controller: _ref,
              decoration: InputDecoration(labelText: _mode == TravelMode.train || _mode == TravelMode.flight ? 'PNR' : 'Booking no.'),
            ),
          ),
        ],
      ),
      const SizedBox(height: AppSpacing.sm),
      _priceField('Price for everyone'),
      if (_mode.ticketed) ...[
        const SizedBox(height: AppSpacing.md),
        Wrap(
          spacing: AppSpacing.sm,
          children: [
            for (final (v, l) in const [('confirmed', 'Confirmed'), ('waitlist', 'Waitlisted'), ('rac', 'RAC')])
              ChoiceChip(
                label: Text(l),
                selected: _status == v,
                onSelected: (on) => setState(() => _status = on ? v : null),
              ),
          ],
        ),
      ],
    ],
  ];

  String get _role => switch (_mode) {
    TravelMode.train => 'station',
    TravelMode.flight => 'airport',
    TravelMode.bus => 'bus',
    _ => 'city',
  };

  List<Widget> _stay() => [
    _SpotTile(
      label: 'Where',
      hint: 'Hotel, homestay, a friend\'s place',
      spot: _place,
      icon: Icons.hotel_outlined,
      onTap: () => _pickSpot('stay', _setPlace, current: _place ?? widget.seed?.place),
    ),
    const SizedBox(height: AppSpacing.lg),
    _DateTimeRow(label: 'Check-in', day: _startDay, time: _startTime, onDay: () => _pickDay(true), onTime: () => _pickTime(true)),
    const SizedBox(height: AppSpacing.sm),
    _DateTimeRow(label: 'Check-out', day: _endDay, time: _endTime, onDay: () => _pickDay(false), onTime: () => _pickTime(false)),
    if (_startDay != null && _endDay != null && _days(_startDay!, _endDay!) > 0)
      _Hint(icon: Iconsax.moon, text: _days(_startDay!, _endDay!) == 1 ? '1 night' : '${_days(_startDay!, _endDay!)} nights'),
    ?_fits(),
    const SizedBox(height: AppSpacing.lg),
    Row(
      children: [
        Expanded(child: TextField(controller: _ref, decoration: const InputDecoration(labelText: 'Booking number'))),
        const SizedBox(width: AppSpacing.sm),
        Expanded(child: _priceField('Price for the stay')),
      ],
    ),
  ];

  Widget _priceField(String label) => TextField(
    controller: _price,
    keyboardType: TextInputType.number,
    inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(7)],
    decoration: InputDecoration(labelText: label, prefixText: '\u20B9 '),
  );

  List<Widget> _visit() => [
    _SpotTile(
      label: 'Place',
      hint: 'A sight, a temple, a restaurant',
      spot: _place,
      icon: Iconsax.location,
      onTap: () => _pickSpot('visit', _setPlace, current: _place),
    ),
    const SizedBox(height: AppSpacing.lg),
    _DateTimeRow(label: 'Day', day: _startDay, time: _startTime, onDay: () => _pickDay(true), onTime: () => _pickTime(true)),
    const SizedBox(height: AppSpacing.sm),
    _DateTimeRow(label: 'Until', day: null, time: _endTime, onDay: null, onTime: () => _pickTime(false)),
    ?_fits(),
  ];
}

class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.sm),
    child: Text(
      text.toUpperCase(),
      style: TextStyle(fontSize: 11, letterSpacing: 0.6, fontWeight: FontWeight.w700, color: AppColors.textSecondary),
    ),
  );
}

/// What the days and times just set mean, under their row.
class _Hint extends StatelessWidget {
  const _Hint({required this.icon, required this.text, this.warn = false});

  final IconData icon;
  final String text;
  final bool warn;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 92, top: 6),
    child: Row(
      children: [
        Icon(icon, size: 14, color: warn ? AppColors.warningText : AppColors.textSecondary),
        const SizedBox(width: 6),
        Expanded(child: Text(text, style: TextStyle(fontSize: 12.5, color: warn ? AppColors.warningText : AppColors.textSecondary))),
      ],
    ),
  );
}

class _SpotTile extends StatelessWidget {
  const _SpotTile({required this.label, required this.hint, required this.spot, required this.icon, required this.onTap});

  final String label;
  final String hint;
  final TripSpot? spot;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final s = spot;
    return Material(
      color: scheme.surfaceContainer,
      shape: RoundedRectangleBorder(borderRadius: AppRadii.lgAll, side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.6))),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Row(
            children: [
              IconDisc(icon, size: 36),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppColors.textSecondary)),
                    Text(
                      s?.name ?? hint,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: s == null ? FontWeight.w400 : FontWeight.w600,
                        color: s == null ? AppColors.textHint : null,
                      ),
                    ),
                    if (s?.city != null || (s != null && !s.placed))
                      Text(
                        s!.placed ? s.city! : 'Not on the map yet',
                        style: TextStyle(fontSize: 12, color: s.placed ? AppColors.textSecondary : AppColors.warningText),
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

class _DateTimeRow extends StatelessWidget {
  static final _compact = OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10), minimumSize: const Size(0, 44));

  const _DateTimeRow({required this.label, required this.day, required this.time, required this.onDay, required this.onTime});

  final String label;
  final DateTime? day;
  final TimeOfDay? time;
  final VoidCallback? onDay;
  final VoidCallback onTime;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      SizedBox(
        width: 84,
        child: Text(label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
      ),
      if (onDay != null)
        Expanded(
          flex: 3,
          child: OutlinedButton.icon(
            style: _compact,
            onPressed: onDay,
            icon: const Icon(Iconsax.calendar_1, size: 16),
            label: Text(day == null ? 'Date' : dayText(day!)),
          ),
        )
      else
        const Spacer(flex: 3),
      const SizedBox(width: AppSpacing.sm),
      Expanded(
        flex: 2,
        child: OutlinedButton.icon(
          style: _compact,
          onPressed: onTime,
          icon: const Icon(Iconsax.clock, size: 16),
          label: Text(time == null ? 'Time' : time!.format(context)),
        ),
      ),
    ],
  );
}

// ---------------------------------------------------------------------------------------- picking a place

/// Finds a place: by search (Google Places), from the offline city guide, on the map, or where the
/// traveller is. Stations and airports can be found by name or code ("CBE"). Returns a [TripSpot].
class SpotPicker extends StatefulWidget {
  const SpotPicker({super.key, required this.role, this.initial});

  /// station, airport, bus, city, stay, visit.
  final String role;
  final TripSpot? initial;

  @override
  State<SpotPicker> createState() => _SpotPickerState();
}

class _SpotPickerState extends State<SpotPicker> {
  final _query = TextEditingController();
  final _places = gp.PlacesClient.shared;
  final _session = gp.PlaceSession();
  Timer? _debounce;
  List<gp.PlaceSuggestion> _results = const [];
  List<(PackPlace, CityPack)> _guide = const [];
  List<CityPack> _packs = const [];
  bool _busy = false;
  String? _note;
  LocationEstimate? _here;

  @override
  void initState() {
    super.initState();
    _query.text = widget.initial?.name ?? '';
    unawaited(_prepare());
  }

  Future<void> _prepare() async {
    _here = await SaarthiCore.getLastEstimate().catchError((Object _) => null);
    _packs = await CityPacks.instance.onPhone().catchError((Object _) => <CityPack>[]);
    if (_query.text.isNotEmpty) _search(_query.text);
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _search(String q) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      final text = q.trim();
      final low = text.toLowerCase();
      final guide = <(PackPlace, CityPack)>[
        if (text.length >= 2 && (widget.role == 'visit' || widget.role == 'stay'))
          for (final p in _packs)
            for (final pl in p.places)
              if (pl.name.toLowerCase().contains(low) && pl.lat != null) (pl, p),
      ];
      List<gp.PlaceSuggestion> res = const [];
      if (text.length >= 2) {
        try {
          res = await _places.autocomplete(text, sessionToken: _session.token, biasLat: _here?.lat, biasLng: _here?.lon);
        } catch (_) {
          res = const [];
        }
      }
      if (!mounted) return;
      setState(() {
        _guide = guide.take(5).toList();
        _results = res;
        _note = null;
      });
    });
  }

  Future<void> _choose(gp.PlaceSuggestion s) async {
    setState(() => _busy = true);
    try {
      final d = await _places.details(s.placeId, sessionToken: _session.token);
      _session.end();
      if (!mounted || d == null) return;
      Navigator.pop(
        context,
        TripSpot(name: d.name.isEmpty ? s.primaryText : d.name, city: d.city, address: d.formattedAddress, lat: d.latitude, lng: d.longitude, gplace: d.id),
      );
    } catch (_) {
      if (mounted) setState(() => _note = 'That place could not be opened. Try another, or pick it on the map.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resolveTyped() async {
    final text = _query.text.trim();
    if (text.length < 2) return;
    setState(() => _busy = true);
    final code = RegExp(r'^[A-Za-z]{2,5}$').hasMatch(text) ? text.toUpperCase() : null;
    final spot = await TripApi.instance.resolve(text, code: code, role: widget.role);
    if (!mounted) return;
    setState(() => _busy = false);
    if (spot == null) {
      setState(() => _note = 'Could not find "$text". Try the full name, or pick it on the map.');
    } else {
      Navigator.pop(context, spot);
    }
  }

  Future<void> _onMap() async {
    final spot = await Navigator.of(context).push<TripSpot>(
      MaterialPageRoute(
        builder: (_) => MapPickScreen(
          start: widget.initial?.placed == true
              ? LatLng(widget.initial!.lat!, widget.initial!.lng!)
              : (_here == null ? null : LatLng(_here!.lat, _here!.lon)),
        ),
      ),
    );
    if (spot != null && mounted) Navigator.pop(context, spot);
  }

  Future<void> _useHere() async {
    final h = _here ?? await SaarthiCore.getLastEstimate().catchError((Object _) => null);
    if (h == null) {
      setState(() => _note = 'Your position is not known yet. Pick it on the map.');
      return;
    }
    final named = await nameOf(h.lat, h.lon);
    if (mounted) Navigator.pop(context, TripSpot(name: named.$1 ?? 'Where I am', city: named.$2, lat: h.lat, lng: h.lon));
  }

  @override
  Widget build(BuildContext context) {
    final typed = _query.text.trim();
    final transport = widget.role == 'station' || widget.role == 'airport' || widget.role == 'bus';
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        titleSpacing: 0,
        title: TextField(
          controller: _query,
          autofocus: true,
          onChanged: (q) {
            setState(() {});
            _search(q);
          },
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => transport ? _resolveTyped() : null,
          decoration: InputDecoration(
            hintText: switch (widget.role) {
              'station' => 'Station name or code (CBE)',
              'airport' => 'Airport or city (BLR)',
              'bus' => 'Bus stand or city',
              'stay' => 'Hotel or address',
              'city' => 'City or town',
              _ => 'Search a place',
            },
            border: InputBorder.none,
            filled: false,
          ),
        ),
        bottom: _busy ? const PreferredSize(preferredSize: Size.fromHeight(2), child: LinearProgressIndicator(minHeight: 2)) : null,
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.xs),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(onPressed: _onMap, icon: const Icon(Iconsax.map_1, size: 16), label: const Text('On the map')),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: OutlinedButton.icon(onPressed: _useHere, icon: const Icon(Iconsax.gps, size: 16), label: const Text('Where I am')),
                ),
              ],
            ),
          ),
          if (_note != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, 0),
              child: PointLine(icon: Iconsax.info_circle, text: _note!, color: AppColors.warningText),
            ),
          if (transport && typed.length >= 2)
            ListTile(
              leading: IconDisc(widget.role == 'airport' ? Icons.flight_outlined : (widget.role == 'bus' ? Icons.directions_bus_outlined : Icons.train_outlined), size: 36),
              title: Text('Find "$typed"'),
              subtitle: Text(widget.role == 'airport' ? 'As an airport' : (widget.role == 'bus' ? 'As a bus stand' : 'As a railway station')),
              onTap: _resolveTyped,
            ),
          if (_guide.isNotEmpty) ...[
            _Heading('From the city guide', Iconsax.book_1),
            for (final (p, pack) in _guide)
              ListTile(
                leading: IconDisc(cardIcon(p.category), size: 36, color: kindColor(ItemKind.visit)),
                title: Text(p.name),
                subtitle: Text(pack.name),
                onTap: () => Navigator.pop(
                  context,
                  TripSpot(name: p.name, city: pack.name, lat: p.lat, lng: p.lng, placeId: p.id, cityId: pack.id, gplace: p.googlePlaceId, category: p.category),
                ),
              ),
          ],
          if (_results.isNotEmpty) ...[
            _Heading('Places', Iconsax.location),
            for (final r in _results)
              ListTile(
                leading: const IconDisc(Iconsax.location, size: 36),
                title: Text(r.primaryText),
                subtitle: r.secondaryText.isEmpty ? null : Text(r.secondaryText, maxLines: 1, overflow: TextOverflow.ellipsis),
                onTap: () => _choose(r),
              ),
          ],
          if (!transport && typed.length >= 2 && _results.isEmpty && _guide.isEmpty)
            ListTile(
              leading: const IconDisc(Iconsax.search_normal, size: 36),
              title: Text('Find "$typed"'),
              subtitle: const Text('Saarthi looks it up'),
              onTap: _resolveTyped,
            ),
        ],
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text, this.icon);

  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.xs),
    child: Row(
      children: [
        Icon(icon, size: 14, color: AppColors.textSecondary),
        const SizedBox(width: AppSpacing.xs),
        Text(text, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.textSecondary)),
      ],
    ),
  );
}

/// (name, city) of a point from the phone's geocoder; nulls offline.
Future<(String?, String?)> nameOf(double lat, double lng) async {
  final n = await pointName(lat, lng);
  return (n.name, n.city);
}

/// Picks a point by moving the map under a pin; the place's name comes from the phone's geocoder.
class MapPickScreen extends StatefulWidget {
  const MapPickScreen({super.key, this.start});

  final LatLng? start;

  @override
  State<MapPickScreen> createState() => _MapPickScreenState();
}

class _MapPickScreenState extends State<MapPickScreen> {
  static const _india = LatLng(20.5937, 78.9629);
  late LatLng _at = widget.start ?? _india;
  (String?, String?) _name = (null, null);
  Timer? _debounce;
  bool _naming = false;

  @override
  void initState() {
    super.initState();
    if (widget.start != null) _lookup();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _lookup() {
    _debounce?.cancel();
    setState(() => _naming = true);
    _debounce = Timer(const Duration(milliseconds: 450), () async {
      final n = await nameOf(_at.latitude, _at.longitude);
      if (!mounted) return;
      setState(() {
        _name = n;
        _naming = false;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Pick on the map')),
      body: Stack(
        children: [
          GoogleMap(
            initialCameraPosition: CameraPosition(target: _at, zoom: widget.start == null ? 4.5 : 15),
            myLocationEnabled: false,
            zoomControlsEnabled: false,
            mapToolbarEnabled: false,
            onCameraMove: (p) => _at = p.target,
            onCameraIdle: _lookup,
          ),
          IgnorePointer(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 36),
                child: Icon(Icons.location_on, size: 44, color: AppColors.primary),
              ),
            ),
          ),
          Positioned(
            left: AppSpacing.lg,
            right: AppSpacing.lg,
            bottom: AppSpacing.lg,
            child: SafeArea(
              child: Material(
                color: scheme.surface,
                elevation: 3,
                shape: RoundedRectangleBorder(borderRadius: AppRadii.lgAll),
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Row(
                    children: [
                      const IconDisc(Iconsax.location, size: 38),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _naming ? 'Finding the name...' : (_name.$1 ?? 'Pinned place'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                            ),
                            Text(
                              _name.$2 ?? '${_at.latitude.toStringAsFixed(4)}, ${_at.longitude.toStringAsFixed(4)}',
                              style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      FilledButton(
                        onPressed: () => Navigator.pop(
                          context,
                          TripSpot(name: _name.$1 ?? 'Pinned place', city: _name.$2, lat: _at.latitude, lng: _at.longitude),
                        ),
                        child: const Text('Use'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
