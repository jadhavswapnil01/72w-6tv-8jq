// lib/features/onboarding/signup_trip.dart
//
// Sign-up step 2, "Your trip": where, when, and how Saarthi should set the trip up. One screen that
// replaces the old map itinerary and the swipe deck of suggestions.
//
//   Where      pilot cities as one-tap cards, or any city or place by search; several stops in order
//   When       one range for the whole trip (quick chips: this weekend, next week, not sure yet),
//              split across the stops by itself; a stop's own dates can be changed with a tap
//   How        I have bookings (Saarthi reads tickets after sign-up), Plan it for me (Saarthi drafts
//              day by day to their style), I'll pick places (must-sees below), Just exploring
//   Must-sees  the top sights of the first stops, as photo cards to tap
//
// Nothing here needs an account: the stops travel with the registration; what to do with the chosen
// way runs once the account exists ([SignupKickoff]).
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:tourist_safety/core/ui/flush_icon.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../core/places/places_client.dart';
import '../../core/ui/glance.dart';
import '../../screens/auth/registration_chrome.dart';
import '../ai/assistant/assistant_screen.dart';

/// How Saarthi sets the trip up once the account exists.
enum SignupPlan { bookings, planForMe, myself, exploring }

@immutable
class _Choice {
  const _Choice(this.plan, this.icon, this.title, this.detail, this.color);

  final SignupPlan plan;
  final IconData icon;
  final String title;
  final String detail;
  final Color color;
}

const _choices = <_Choice>[
  _Choice(
    SignupPlan.bookings,
    Iconsax.ticket,
    'I have bookings',
    'Tickets, screenshots or a voice note',
    Color(0xFF6366F1),
  ),
  _Choice(SignupPlan.planForMe, Iconsax.magic_star, 'Plan it for me', 'Day by day, to your style', Color(0xFFF97316)),
  _Choice(SignupPlan.myself, Iconsax.edit_2, 'I will pick places', 'Choose the sights below', Color(0xFF0EA5E9)),
  _Choice(
    SignupPlan.exploring,
    Iconsax.discover_1,
    'Just exploring',
    'Ideas for right now, no plan',
    Color(0xFF10B981),
  ),
];

@immutable
class _Pilot {
  const _Pilot(this.name, this.tagline, this.icon, this.color, this.lat, this.lng);

  final String name;
  final String tagline;
  final IconData icon;
  final Color color;
  final double lat;
  final double lng;
}

/// The pilot cities: city guides, risk areas and local tips are richest here.
const _pilots = <_Pilot>[
  _Pilot('Ooty', 'Hills and lakes', Iconsax.tree, Color(0xFF10B981), 11.4102, 76.6950),
  _Pilot('Coonoor', 'Tea gardens', Iconsax.coffee, Color(0xFF84CC16), 11.3530, 76.7959),
  _Pilot('Bengaluru', 'Food and parks', Iconsax.buildings_2, Color(0xFF6366F1), 12.9716, 77.5946),
];

/// One place of the trip (a city or a must-see), in the registration's destination shape.
class _Stop {
  _Stop({
    required this.id,
    required this.name,
    required this.lat,
    required this.lng,
    this.city,
    this.placeId,
    this.range,
    this.sight = false,
  });

  factory _Stop.fromMap(Map<String, dynamic> m) {
    final s = DateTime.tryParse('${m['date_range_start'] ?? ''}');
    final e = DateTime.tryParse('${m['date_range_end'] ?? ''}');
    return _Stop(
      id: '${m['id'] ?? const Uuid().v4()}',
      name: '${m['name'] ?? ''}',
      lat: (m['latitude'] as num?)?.toDouble() ?? 0,
      lng: (m['longitude'] as num?)?.toDouble() ?? 0,
      city: m['city'] as String?,
      placeId: m['place_id'] as String?,
      range: s != null && e != null ? DateTimeRange(start: s, end: e) : null,
      sight: m['is_ai_suggestion'] == true,
    );
  }

  final String id;
  final String name;
  final double lat;
  final double lng;
  final String? city;
  final String? placeId;
  DateTimeRange? range;
  final bool sight;

  /// The traveller set this stop's dates: the trip's range no longer splits over it.
  bool manual = false;

  String get cityName => (city == null || city!.trim().isEmpty) ? name : city!;

  Map<String, dynamic> toMap() => {
    'id': id,
    'name': name,
    'latitude': lat,
    'longitude': lng,
    'city': city ?? name,
    'place_id': placeId,
    'date_range_start': range?.start.toIso8601String(),
    'date_range_end': range?.end.toIso8601String(),
    'is_ai_suggestion': sight,
  };
}

/// Splits [trip] over [count] stops in order: whole days each, the first stops get any extra day.
/// A one-day trip (or more stops than days) puts stops on the same day.
@visibleForTesting
List<DateTimeRange> splitTrip(DateTimeRange trip, int count) {
  if (count <= 0) return const [];
  final start = DateUtils.dateOnly(trip.start);
  final days = DateUtils.dateOnly(trip.end).difference(start).inDays;
  final out = <DateTimeRange>[];
  var at = 0;
  for (var i = 0; i < count; i++) {
    final share = days ~/ count + (i < days % count ? 1 : 0);
    final from = start.add(Duration(days: at.clamp(0, days)));
    final to = i == count - 1 ? start.add(Duration(days: days)) : from.add(Duration(days: share));
    out.add(DateTimeRange(start: from, end: to.isBefore(from) ? from : to));
    at += share;
  }
  return out;
}

/// The days of stops in order when some have their own dates ([fixed]): the others share what is left before, between and after
/// them, so nobody is in two towns on one day.
@visibleForTesting
List<DateTimeRange> shareTrip(DateTimeRange trip, List<DateTimeRange?> fixed) {
  final out = <DateTimeRange>[];
  var from = DateUtils.dateOnly(trip.start);
  for (var i = 0; i < fixed.length; ) {
    final own = fixed[i];
    if (own != null) {
      out.add(own);
      if (own.end.isAfter(from)) from = DateUtils.dateOnly(own.end);
      i++;
      continue;
    }
    var j = i;
    while (j < fixed.length && fixed[j] == null) {
      j++;
    }
    final until = DateUtils.dateOnly(j < fixed.length ? fixed[j]!.start : trip.end);
    out.addAll(splitTrip(DateTimeRange(start: from, end: until.isBefore(from) ? from : until), j - i));
    if (until.isAfter(from)) from = until;
    i = j;
  }
  return out;
}

String _rangeText(DateTimeRange r) {
  final d = DateFormat('d MMM');
  if (DateUtils.isSameDay(r.start, r.end)) return d.format(r.start);
  if (r.start.month == r.end.month) return '${r.start.day} to ${d.format(r.end)}';
  return '${d.format(r.start)} to ${d.format(r.end)}';
}

class SignupTripStep extends StatefulWidget {
  const SignupTripStep({
    super.key,
    required this.initialDestinations,
    required this.initialPlan,
    required this.onChanged,
    required this.onNext,
  });

  final List<Map<String, dynamic>> initialDestinations;
  final SignupPlan? initialPlan;
  final void Function(List<Map<String, dynamic>> destinations, SignupPlan plan) onChanged;
  final VoidCallback onNext;

  @override
  State<SignupTripStep> createState() => _SignupTripStepState();
}

class _SignupTripStepState extends State<SignupTripStep> {
  final _places = PlacesClient.shared;
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  String _session = const Uuid().v4();
  Timer? _debounce;
  List<PlaceSuggestion> _found = const [];
  bool _searching = false;
  bool _adding = false;

  final _stops = <_Stop>[];
  final _sights = <String, _Stop>{}; // picked must-sees by place id
  DateTimeRange? _trip;
  bool _datesOpen = false; // "Not sure yet" picked
  late SignupPlan _plan;

  // Must-see ideas for the first stops.
  String? _ideasFor;
  List<PlaceSummary> _ideas = const [];
  final _photos = <String, String>{};
  bool _ideasLoading = false;
  bool _ideasFailed = false;

  @override
  void initState() {
    super.initState();
    for (final m in widget.initialDestinations) {
      final s = _Stop.fromMap(m);
      if (s.name.isEmpty) continue;
      if (s.sight) {
        _sights[s.placeId ?? s.id] = s;
      } else {
        _stops.add(s);
      }
    }
    final ranges = _stops.map((s) => s.range).whereType<DateTimeRange>().toList();
    if (ranges.isNotEmpty) {
      ranges.sort((a, b) => a.start.compareTo(b.start));
      final end = ranges.map((r) => r.end).reduce((a, b) => a.isAfter(b) ? a : b);
      _trip = DateTimeRange(start: ranges.first.start, end: end);
    }
    _plan = widget.initialPlan ?? (_stops.isEmpty ? SignupPlan.planForMe : SignupPlan.myself);
    _search.addListener(_onQuery);
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadIdeas());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  // ───────────────────────── changes ─────────────────────────

  void _changed() {
    if (_trip != null) {
      final parts = shareTrip(_trip!, [for (final s in _stops) s.manual ? s.range : null]);
      for (var i = 0; i < _stops.length; i++) {
        _stops[i].range = parts[i];
      }
    }
    // A must-see takes its city's dates (or the trip's).
    for (final s in _sights.values) {
      final home = _stops.where((c) => c.cityName.toLowerCase() == (s.city ?? '').toLowerCase()).firstOrNull;
      s.range = home?.range ?? _trip;
    }
    final out = <Map<String, dynamic>>[];
    for (final c in _stops) {
      out.add(c.toMap());
      for (final s in _sights.values) {
        if ((s.city ?? '').toLowerCase() == c.cityName.toLowerCase()) out.add(s.toMap());
      }
    }
    for (final s in _sights.values) {
      if (!_stops.any((c) => c.cityName.toLowerCase() == (s.city ?? '').toLowerCase())) out.add(s.toMap());
    }
    widget.onChanged(out, _plan);
    setState(() {});
    _loadIdeas();
  }

  void _addStop(_Stop s) {
    if (_stops.any((x) => x.cityName.toLowerCase() == s.cityName.toLowerCase())) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${s.cityName} is already in your trip')));
      return;
    }
    if (_stops.length >= 6) return;
    HapticFeedback.selectionClick();
    _stops.add(s);
    _changed();
  }

  void _removeStop(_Stop s) {
    HapticFeedback.selectionClick();
    _stops.remove(s);
    _sights.removeWhere((_, v) => (v.city ?? '').toLowerCase() == s.cityName.toLowerCase());
    _changed();
  }

  void _togglePilot(_Pilot p) {
    final have = _stops.where((s) => s.cityName.toLowerCase() == p.name.toLowerCase()).firstOrNull;
    if (have != null) {
      _removeStop(have);
    } else {
      _addStop(_Stop(id: const Uuid().v4(), name: p.name, city: p.name, lat: p.lat, lng: p.lng));
    }
  }

  void _onQuery() {
    _debounce?.cancel();
    final q = _search.text.trim();
    if (q.length < 2) {
      if (_found.isNotEmpty || _searching) {
        setState(() {
          _found = const [];
          _searching = false;
        });
      }
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      setState(() => _searching = true);
      try {
        final r = await _places.autocomplete(q, sessionToken: _session);
        if (mounted && _search.text.trim() == q) setState(() => _found = r.take(5).toList());
      } catch (_) {
        if (mounted) setState(() => _found = const []);
      } finally {
        if (mounted) setState(() => _searching = false);
      }
    });
  }

  Future<void> _pick(PlaceSuggestion s) async {
    if (_adding) return;
    setState(() => _adding = true);
    try {
      final d = await _places.details(s.placeId, sessionToken: _session);
      _session = const Uuid().v4(); // a session ends with a details call
      if (d == null || !mounted) return;
      _search.clear();
      _searchFocus.unfocus();
      _found = const [];
      _addStop(
        _Stop(
          id: const Uuid().v4(),
          name: d.name.isNotEmpty ? d.name : s.primaryText,
          city: d.city ?? s.primaryText,
          placeId: d.id,
          lat: d.latitude,
          lng: d.longitude,
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('That place did not load. Check your connection.')));
      }
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  // ───────────────────────── dates ─────────────────────────

  DateTime get _today => DateUtils.dateOnly(DateTime.now());

  void _setTrip(DateTimeRange? r) {
    HapticFeedback.selectionClick();
    _trip = r;
    _datesOpen = r == null;
    for (final s in _stops) {
      s.manual = false;
      if (r == null) s.range = null;
    }
    _changed();
  }

  void _weekend() {
    final t = _today;
    var sat = t.add(Duration(days: (DateTime.saturday - t.weekday) % 7));
    if (t.weekday == DateTime.sunday) sat = t;
    _setTrip(DateTimeRange(start: sat, end: sat.weekday == DateTime.sunday ? sat : sat.add(const Duration(days: 1))));
  }

  void _nextWeek() {
    final t = _today;
    final mon = t.add(Duration(days: 8 - t.weekday));
    _setTrip(DateTimeRange(start: mon, end: mon.add(const Duration(days: 4))));
  }

  Future<void> _pickTrip() async {
    final r = await showDateRangePicker(
      context: context,
      firstDate: _today,
      lastDate: _today.add(const Duration(days: 730)),
      initialDateRange: _trip,
      helpText: 'Your trip dates',
      saveText: 'Done',
    );
    if (r != null) _setTrip(r);
  }

  Future<void> _pickStopDates(_Stop s) async {
    final first = _trip?.start ?? _today;
    final last = _trip?.end ?? _today.add(const Duration(days: 730));
    final r = await showDateRangePicker(
      context: context,
      firstDate: first.isBefore(_today) ? first : _today,
      lastDate: last,
      initialDateRange: s.range,
      helpText: 'Days in ${s.cityName}',
      saveText: 'Done',
    );
    if (r == null) return;
    s.range = r;
    s.manual = true;
    if (_trip == null) {
      _trip = r;
      _datesOpen = false;
    }
    _changed();
  }

  // ───────────────────────── must-sees ─────────────────────────

  bool get _showIdeas => _stops.isNotEmpty && (_plan == SignupPlan.myself || _plan == SignupPlan.planForMe);

  Future<void> _loadIdeas() async {
    if (!_showIdeas) return;
    final cities = _stops.take(2).map((s) => s.cityName).toList();
    final key = cities.join('|');
    if (key == _ideasFor && !_ideasFailed) return;
    _ideasFor = key;
    setState(() {
      _ideasLoading = true;
      _ideasFailed = false;
    });
    try {
      final per = await Future.wait(
        cities.map(
          (c) => _places
              .searchText('top sights in $c', includedType: 'tourist_attraction', maxResults: 6)
              .then((l) => [for (final p in l) (c, p)])
              .catchError((Object _) => <(String, PlaceSummary)>[]),
        ),
      );
      if (!mounted || _ideasFor != key) return;
      final merged = <PlaceSummary>[];
      final cityOf = <String, String>{};
      for (var i = 0; i < 6; i++) {
        for (final l in per) {
          if (i < l.length && !merged.any((m) => m.id == l[i].$2.id)) {
            merged.add(l[i].$2);
            cityOf[l[i].$2.id] = l[i].$1;
          }
        }
      }
      _ideaCity
        ..clear()
        ..addAll(cityOf);
      setState(() {
        _ideas = merged.take(10).toList();
        _ideasFailed = merged.isEmpty && per.every((l) => l.isEmpty);
      });
      for (final p in _ideas) {
        if (p.photoNames.isEmpty || _photos.containsKey(p.id)) continue;
        unawaited(
          _places
              .photoUri(p.photoNames.first, maxWidthPx: 400)
              .then((u) {
                if (u != null && mounted) setState(() => _photos[p.id] = u);
              })
              .catchError((Object _) {}),
        );
      }
    } finally {
      if (mounted) setState(() => _ideasLoading = false);
    }
  }

  final _ideaCity = <String, String>{};

  void _toggleSight(PlaceSummary p) {
    HapticFeedback.selectionClick();
    if (_sights.remove(p.id) == null) {
      _sights[p.id] = _Stop(
        id: 'sight_${p.id}',
        name: p.name,
        lat: p.latitude,
        lng: p.longitude,
        city: _ideaCity[p.id],
        placeId: p.id,
        sight: true,
      );
    }
    _changed();
  }

  void _choose(SignupPlan p) {
    HapticFeedback.selectionClick();
    _plan = p;
    _changed();
  }

  // ───────────────────────── build ─────────────────────────

  String get _actionNote => switch (_plan) {
    SignupPlan.bookings => 'After sign-up, add your tickets and Saarthi builds the trip',
    SignupPlan.planForMe =>
      _stops.isEmpty
          ? 'Add where you are going and Saarthi drafts the days'
          : 'After sign-up, Saarthi drafts your days to check and keep',
    SignupPlan.myself =>
      _sights.isEmpty
          ? 'Pick a few sights, or add them later'
          : '${_sights.length} sight${_sights.length == 1 ? '' : 's'} picked',
    SignupPlan.exploring => 'Saarthi shows what is good wherever you are',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Scaffold(
      body: Column(
        children: [
          Expanded(
            child: Stack(
              children: [
                ListView(
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    RegistrationHeader.inset(context),
                    AppSpacing.lg,
                    AppSpacing.xl,
                  ),
                  children: [
                    Text(
                      'Where are you headed?',
                      style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    const PointLine(
                      icon: Iconsax.document_download,
                      text: 'City guides and maps get ready for offline use',
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    Row(
                      children: [
                        for (final p in _pilots) ...[
                          Expanded(
                            child: _PilotCard(
                              pilot: p,
                              selected: _stops.any((s) => s.cityName.toLowerCase() == p.name.toLowerCase()),
                              onTap: () => _togglePilot(p),
                            ),
                          ),
                          if (p != _pilots.last) const SizedBox(width: AppSpacing.sm),
                        ],
                      ],
                    ),
                    const SizedBox(height: AppSpacing.md),
                    TextField(
                      controller: _search,
                      focusNode: _searchFocus,
                      textInputAction: TextInputAction.search,
                      textCapitalization: TextCapitalization.words,
                      decoration: InputDecoration(
                        hintText: 'Another city or place',
                        prefixIcon: const Icon(Iconsax.search_normal_1, size: 20),
                        suffixIcon: _searching || _adding
                            ? const Padding(
                                padding: EdgeInsets.all(14),
                                child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                              )
                            : null,
                        filled: true,
                        border: OutlineInputBorder(borderRadius: AppRadii.lgAll, borderSide: BorderSide.none),
                      ),
                    ),
                    if (_found.isNotEmpty)
                      Card(
                        margin: const EdgeInsets.only(top: AppSpacing.xs),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          children: [
                            for (final s in _found)
                              ListTile(
                                dense: true,
                                leading: const Icon(Iconsax.location_add, size: 20),
                                title: Text(s.primaryText, maxLines: 1, overflow: TextOverflow.ellipsis),
                                subtitle: s.secondaryText.isEmpty
                                    ? null
                                    : Text(s.secondaryText, maxLines: 1, overflow: TextOverflow.ellipsis),
                                onTap: () => _pick(s),
                              ),
                          ],
                        ),
                      ),
                    if (_stops.isNotEmpty) ...[
                      const SizedBox(height: AppSpacing.lg),
                      _StopsLine(stops: _stops, onDates: _pickStopDates, onRemove: _removeStop),
                    ],
                    const SizedBox(height: AppSpacing.xl),
                    _Section(icon: Iconsax.calendar_1, title: 'When?'),
                    const SizedBox(height: AppSpacing.sm),
                    _DatesTile(trip: _trip, open: _datesOpen, onTap: _pickTrip),
                    const SizedBox(height: AppSpacing.sm),
                    Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: AppSpacing.sm,
                      children: [
                        ActionChip(
                          avatar: const Icon(Iconsax.sun_1, size: 16),
                          label: const Text('This weekend'),
                          onPressed: _weekend,
                        ),
                        ActionChip(
                          avatar: const Icon(Iconsax.calendar, size: 16),
                          label: const Text('Next week'),
                          onPressed: _nextWeek,
                        ),
                        FilterChip(
                          avatar: const Icon(Iconsax.clock, size: 16),
                          label: const Text('Not sure yet'),
                          showCheckmark: false,
                          selected: _datesOpen,
                          onSelected: (_) => _setTrip(null),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xl),
                    _Section(icon: Iconsax.magic_star, title: 'How should Saarthi set it up?'),
                    const SizedBox(height: AppSpacing.sm),
                    GridView.count(
                      crossAxisCount: 2,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      mainAxisSpacing: AppSpacing.sm,
                      crossAxisSpacing: AppSpacing.sm,
                      childAspectRatio: 1.45,
                      children: [
                        for (final c in _choices)
                          _ChoiceCard(choice: c, selected: _plan == c.plan, onTap: () => _choose(c.plan)),
                      ],
                    ),
                    if (_plan == SignupPlan.bookings) ...[const SizedBox(height: AppSpacing.md), const _BookingKinds()],
                    if (_showIdeas) ...[
                      const SizedBox(height: AppSpacing.xl),
                      _Section(
                        icon: Iconsax.star_1,
                        title: 'Must-sees',
                        trailing: _sights.isEmpty ? 'tap to add' : '${_sights.length} picked',
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      if (_ideasLoading && _ideas.isEmpty)
                        const _IdeasSkeleton()
                      else if (_ideasFailed || _ideas.isEmpty)
                        const PointLine(
                          icon: Iconsax.wifi_square,
                          text: 'Ideas need internet. Add places later from your trip.',
                        )
                      else
                        SizedBox(
                          height: 172,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: _ideas.length,
                            separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.sm),
                            itemBuilder: (_, i) {
                              final p = _ideas[i];
                              return _SightCard(
                                place: p,
                                city: _ideaCity[p.id],
                                photo: _photos[p.id],
                                selected: _sights.containsKey(p.id),
                                onTap: () => _toggleSight(p),
                              );
                            },
                          ),
                        ),
                    ],
                    const SizedBox(height: AppSpacing.lg),
                    Row(
                      children: [
                        Icon(Iconsax.edit, size: 16, color: scheme.onSurfaceVariant),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: Text(
                            'Change anything later in Trip, or just ask Saarthi',
                            style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const Positioned(top: 0, left: 0, right: 0, child: RegistrationHeader(step: RegistrationSteps.trip)),
              ],
            ),
          ),
          // While they type a town, what is found needs the room.
          if (MediaQuery.viewInsetsOf(context).bottom == 0)
            RegistrationAction(label: 'Next: your style', note: _actionNote, onPressed: widget.onNext),
        ],
      ),
    );
  }
}

// ───────────────────────── pieces ─────────────────────────

class _Section extends StatelessWidget {
  const _Section({required this.icon, required this.title, this.trailing});

  final IconData icon;
  final String title;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Row(
      children: [
        Icon(icon, size: 18, color: scheme.primary),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        ),
        if (trailing != null)
          Text(trailing!, style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant)),
      ],
    );
  }
}

class _PilotCard extends StatelessWidget {
  const _PilotCard({required this.pilot, required this.selected, required this.onTap});

  final _Pilot pilot;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final c = pilot.color;
    return Semantics(
      button: true,
      selected: selected,
      label: '${pilot.name}, ${pilot.tagline}',
      excludeSemantics: true,
      child: AnimatedContainer(
        duration: AppMotion.medium,
        curve: AppMotion.standard,
        decoration: BoxDecoration(
          borderRadius: AppRadii.lgAll,
          color: selected ? c.withValues(alpha: 0.14) : scheme.surfaceContainerLow,
          border: Border.all(color: selected ? c : scheme.outlineVariant, width: selected ? 1.6 : 1),
        ),
        child: InkWell(
          borderRadius: AppRadii.lgAll,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    IconDisc(pilot.icon, color: c, size: 34),
                    const Spacer(),
                    AnimatedSwitcher(
                      duration: AppMotion.short,
                      child: selected
                          ? FlushIcon(Iconsax.tick_circle5, key: const ValueKey(1), size: 20, color: c)
                          : Icon(Iconsax.add_circle, key: const ValueKey(0), size: 20, color: scheme.outline),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  pilot.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
                ),
                Text(
                  pilot.tagline,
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

/// The stops in order, as a line with numbered dots: name, days, change dates, remove.
class _StopsLine extends StatelessWidget {
  const _StopsLine({required this.stops, required this.onDates, required this.onRemove});

  final List<_Stop> stops;
  final void Function(_Stop) onDates;
  final void Function(_Stop) onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: AppRadii.lgAll,
        color: scheme.surfaceContainerLow,
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
        child: Column(
          children: [
            for (var i = 0; i < stops.length; i++)
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: 48,
                      child: Column(
                        children: [
                          Expanded(
                            child: Container(
                              width: 2,
                              color: i == 0 ? Colors.transparent : scheme.primary.withValues(alpha: 0.3),
                            ),
                          ),
                          CircleAvatar(
                            radius: 12,
                            backgroundColor: scheme.primary,
                            child: Text(
                              '${i + 1}',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: scheme.onPrimary,
                                fontWeight: FontWeight.w800,
                              ),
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
                        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              stops[i].name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(height: 2),
                            InkWell(
                              borderRadius: AppRadii.pillAll,
                              onTap: () => onDates(stops[i]),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 2),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Iconsax.calendar_edit, size: 14, color: scheme.primary),
                                    const SizedBox(width: AppSpacing.xs),
                                    Text(
                                      stops[i].range == null ? 'Any days' : _rangeText(stops[i].range!),
                                      style: theme.textTheme.labelMedium?.copyWith(
                                        color: scheme.primary,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Remove ${stops[i].name}',
                      icon: Icon(Iconsax.close_circle, size: 20, color: scheme.onSurfaceVariant),
                      onPressed: () => onRemove(stops[i]),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _DatesTile extends StatelessWidget {
  const _DatesTile({required this.trip, required this.open, required this.onTap});

  final DateTimeRange? trip;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final t = trip;
    final nights = t == null ? 0 : DateUtils.dateOnly(t.end).difference(DateUtils.dateOnly(t.start)).inDays;
    return Material(
      color: scheme.surfaceContainerLow,
      borderRadius: AppRadii.lgAll,
      child: InkWell(
        borderRadius: AppRadii.lgAll,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Row(
            children: [
              const IconDisc(Iconsax.calendar_1, size: 40),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t != null ? _rangeText(t) : (open ? 'Dates open' : 'Pick your dates'),
                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      t != null
                          ? (nights == 0 ? 'A day trip' : '$nights night${nights == 1 ? '' : 's'}')
                          : (open ? 'Saarthi plans by the day you arrive' : 'Tap to choose a range'),
                      style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              Icon(Iconsax.arrow_right_3, size: 18, color: scheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChoiceCard extends StatelessWidget {
  const _ChoiceCard({required this.choice, required this.selected, required this.onTap});

  final _Choice choice;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final c = choice.color;
    return Semantics(
      button: true,
      selected: selected,
      label: '${choice.title}. ${choice.detail}',
      excludeSemantics: true,
      child: AnimatedContainer(
        duration: AppMotion.medium,
        curve: AppMotion.standard,
        decoration: BoxDecoration(
          borderRadius: AppRadii.lgAll,
          color: selected ? c.withValues(alpha: 0.12) : scheme.surfaceContainerLow,
          border: Border.all(
            color: selected ? c : scheme.outlineVariant.withValues(alpha: 0.7),
            width: selected ? 1.6 : 1,
          ),
        ),
        child: InkWell(
          borderRadius: AppRadii.lgAll,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    IconDisc(choice.icon, color: c, size: 32),
                    const Spacer(),
                    if (selected) FlushIcon(Iconsax.tick_circle5, size: 18, color: c),
                  ],
                ),
                const Spacer(),
                Text(
                  choice.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
                ),
                Text(
                  choice.detail,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant, height: 1.25),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// What "I have bookings" can read, as icons: so the choice is clear without a paragraph.
class _BookingKinds extends StatelessWidget {
  const _BookingKinds();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    const kinds = [
      (Iconsax.document_text, 'Ticket PDFs'),
      (Iconsax.gallery, 'Screenshots'),
      (Iconsax.message_text, 'Messages'),
      (Iconsax.microphone_2, 'Voice note'),
    ];
    return Row(
      children: [
        for (final k in kinds)
          Expanded(
            child: Column(
              children: [
                IconDisc(k.$1, color: const Color(0xFF6366F1), size: 36),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  k.$2,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _SightCard extends StatelessWidget {
  const _SightCard({
    required this.place,
    required this.city,
    required this.photo,
    required this.selected,
    required this.onTap,
  });

  final PlaceSummary place;
  final String? city;
  final String? photo;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: place.name,
      excludeSemantics: true,
      child: SizedBox(
        width: 140,
        child: Material(
          color: scheme.surfaceContainerLow,
          borderRadius: AppRadii.lgAll,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height: 96,
                  width: double.infinity,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (photo != null)
                        Image.network(photo!, fit: BoxFit.cover, errorBuilder: (_, _, _) => const _PhotoBlank())
                      else
                        const _PhotoBlank(),
                      Positioned(
                        top: 6,
                        right: 6,
                        child: AnimatedContainer(
                          duration: AppMotion.short,
                          padding: const EdgeInsets.all(2),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: selected ? scheme.primary : Colors.black.withValues(alpha: 0.35),
                          ),
                          child: Icon(
                            selected ? Icons.check_rounded : Icons.add_rounded,
                            size: 18,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(AppSpacing.sm, AppSpacing.sm, AppSpacing.sm, 0),
                  child: Text(
                    place.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700, height: 1.2),
                  ),
                ),
                const Spacer(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(AppSpacing.sm, 0, AppSpacing.sm, AppSpacing.sm),
                  child: Row(
                    children: [
                      if (place.rating != null) ...[
                        const Icon(Iconsax.star_1, size: 12, color: Color(0xFFF59E0B)),
                        const SizedBox(width: 2),
                        Text(place.rating!.toStringAsFixed(1), style: theme.textTheme.labelSmall),
                        const SizedBox(width: AppSpacing.xs),
                      ],
                      if (city != null)
                        Expanded(
                          child: Text(
                            city!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PhotoBlank extends StatelessWidget {
  const _PhotoBlank();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: scheme.primary.withValues(alpha: 0.08),
      child: Center(child: Icon(Iconsax.gallery, color: scheme.primary.withValues(alpha: 0.5))),
    );
  }
}

class _IdeasSkeleton extends StatelessWidget {
  const _IdeasSkeleton();

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme.surfaceContainerHigh;
    return SizedBox(
      height: 172,
      child: Row(
        children: [
          for (var i = 0; i < 3; i++) ...[
            Container(
              width: 140,
              decoration: BoxDecoration(color: c, borderRadius: AppRadii.lgAll),
            ),
            const SizedBox(width: AppSpacing.sm),
          ],
        ],
      ),
    );
  }
}

/// Runs the way chosen at sign-up once the account exists: open the ticket reader, ask Saarthi to plan,
/// open the trip, or just land on Home.
abstract final class SignupKickoff {
  static void run(BuildContext context, {required SignupPlan plan, required List<Map<String, dynamic>> destinations}) {
    final router = GoRouter.of(context);
    switch (plan) {
      case SignupPlan.bookings:
        router.go(Routes.home);
        Future<void>.delayed(const Duration(milliseconds: 450), () => router.push(Routes.tripImport));
      case SignupPlan.planForMe:
        AssistantScreen.ask(context, planQuestion(destinations));
      case SignupPlan.myself:
        router.go(destinations.isEmpty ? Routes.home : Routes.trip);
      case SignupPlan.exploring:
        router.go(Routes.home);
    }
  }

  /// "Plan my trip to Ooty (20 to 22 Dec) and Coonoor (22 to 23 Dec), day by day. Include ..."
  @visibleForTesting
  static String planQuestion(List<Map<String, dynamic>> destinations) {
    final cities = destinations.where((d) => d['is_ai_suggestion'] != true).toList();
    final sights = destinations.where((d) => d['is_ai_suggestion'] == true).map((d) => '${d['name']}').toList();
    if (cities.isEmpty) return 'Plan my day here';
    String part(Map<String, dynamic> d) {
      final s = DateTime.tryParse('${d['date_range_start'] ?? ''}');
      final e = DateTime.tryParse('${d['date_range_end'] ?? ''}');
      final name = '${d['city'] ?? d['name']}';
      return s != null && e != null ? '$name (${_rangeText(DateTimeRange(start: s, end: e))})' : name;
    }

    final names = cities.map(part).toList();
    final where = names.length == 1
        ? names.first
        : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
    final dated = cities.any((d) => d['date_range_start'] != null);
    final buf = StringBuffer('Plan my trip to $where, day by day${dated ? '' : ' for 3 days'}.');
    if (sights.isNotEmpty) buf.write(' Include ${sights.take(6).join(', ')}.');
    return buf.toString();
  }
}
