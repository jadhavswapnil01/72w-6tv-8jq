// lib/features/map/show_sheet.dart
//
// "Show on map": the places near here by kind, and what the map itself shows (the trip, risk zones, people, its look). A tap shows
// or hides at once on the map behind; the sheet stays for the next one.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/motion.dart';
import '../../utils/app_colors.dart';
import '../near/near.dart';
import '../trips/day_line.dart' show PartTitle;
import 'map_layers.dart';
import 'map_sheet.dart';

const _near = [
  (
    'Help',
    [NearKind.pharmacy, NearKind.hospital, NearKind.clinic, NearKind.police, NearKind.toilets, NearKind.atm, NearKind.exchange, NearKind.information],
  ),
  ('Food and shops', [NearKind.food, NearKind.veg, NearKind.tea, NearKind.bakery, NearKind.shop, NearKind.market, NearKind.phone, NearKind.laundry]),
  ('See and stay', [NearKind.sight, NearKind.view, NearKind.hotel, NearKind.hostel]),
  (
    'Getting around',
    [NearKind.station, NearKind.bus, NearKind.taxi, NearKind.parking, NearKind.fuel, NearKind.ev, NearKind.repair, NearKind.luggage],
  ),
];

/// How many of each stand on the map, or would.
typedef MapCounts = ({int stops, int roads, int done, int saved, int zones, int notes, int? people});

class ShowSheet extends StatefulWidget {
  const ShowSheet({
    super.key,
    required this.layers,
    required this.counts,
    required this.near,
    required this.used,
    required this.onLayers,
    required this.onKind,
    required this.onSearch,
    required this.onClear,
    required this.onClose,
    this.latest,
    this.onLatest,
    this.onPeople,
    this.tonight,
    this.isTonight = false,
    this.onTonight,
    this.controller,
    this.maxSize = 0.9,
  });

  static double low(BuildContext context, double height) =>
      ((MapSheetHeader.heightOf(context) + _searchHeight + 66 * MediaQuery.textScalerOf(context).scale(1) + MediaQuery.paddingOf(context).bottom) /
              height)
          .clamp(0.12, 0.44);

  static const _searchHeight = 60.0;

  final MapLayers layers;
  final MapCounts counts;

  /// The kinds on the map; null while one is looked for.
  final Map<NearKind, NearFound?> near;

  /// Looked for last time.
  final List<NearKind> used;
  final ValueChanged<MapLayers> onLayers;
  final ValueChanged<NearKind> onKind;

  /// These words are to be searched on the map.
  final ValueChanged<String> onSearch;
  final VoidCallback onClear;
  final VoidCallback onClose;

  /// The nearest one of what was just asked for.
  final (NearKind, NearPlace)? latest;
  final VoidCallback? onLatest;

  /// Whether the people of the groups are shown; null while they are asked for.
  final VoidCallback? onPeople;

  /// This evening, when zones change with the hour and it is still to come.
  final DateTime? tonight;
  final bool isTonight;
  final ValueChanged<bool>? onTonight;
  final DraggableScrollableController? controller;
  final double maxSize;

  @override
  State<ShowSheet> createState() => _ShowSheetState();
}

class _ShowSheetState extends State<ShowSheet> {
  final _words = TextEditingController();
  final _focus = FocusNode();
  bool _mapPart = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
  }

  @override
  void dispose() {
    _words.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// The keyboard needs the lower half.
  void _onFocus() {
    final c = widget.controller;
    if (_focus.hasFocus && c != null && c.isAttached) {
      unawaited(c.animateTo(widget.maxSize, duration: AppMotion.medium, curve: AppMotion.standard));
    }
  }

  void _set(MapLayers l) {
    HapticFeedback.selectionClick();
    widget.onLayers(l);
  }

  String get _line {
    final l = widget.layers, n = widget.near.length + l.more;
    if (!l.zones) return 'Risk zones are hidden';
    if (n > 0) return '$n on the map';
    return l.usual ? 'Tap what you want to see' : 'Parts of your trip are hidden';
  }

  @override
  Widget build(BuildContext context) {
    final words = _words.text.trim(), clear = widget.near.isNotEmpty || !widget.layers.usual || widget.isTonight;
    return MapSheet(
      name: 'show',
      low: ShowSheet.low,
      controller: widget.controller,
      maxSize: widget.maxSize,
      onClose: widget.onClose,
      header: MapSheetHeader(
        title: 'Show on map',
        line: _line,
        onClose: widget.onClose,
        actions: [
          if (clear)
            TextButton(
              onPressed: () {
                HapticFeedback.selectionClick();
                widget.onClear();
              },
              child: const Text('Clear all'),
            ),
        ],
        below: Padding(
          padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.sm),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _words,
                focusNode: _focus,
                onChanged: (_) => setState(() {}),
                textInputAction: TextInputAction.search,
                onSubmitted: (v) {
                  if (v.trim().isNotEmpty && _found(v).isEmpty) widget.onSearch(v.trim());
                },
                decoration: InputDecoration(
                  isDense: true,
                  hintText: 'Toilet, chai, petrol',
                  prefixIcon: const Icon(Iconsax.search_normal, size: 18),
                  suffixIcon: words.isEmpty
                      ? null
                      : IconButton(tooltip: 'Clear', onPressed: () => setState(_words.clear), icon: const Icon(Icons.close_rounded, size: 18)),
                  filled: true,
                  fillColor: AppColors.surface,
                  contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.md),
                  border: OutlineInputBorder(borderRadius: AppRadii.pillAll, borderSide: BorderSide.none),
                ),
              ),
              _Latest(latest: widget.latest, onTap: widget.onLatest),
            ],
          ),
        ),
      ),
      children: words.isNotEmpty ? _matches(words) : [_parts(), if (_mapPart) ..._layers() else ..._kinds()],
    );
  }

  /// The two halves of the sheet: neither is a long way down.
  Widget _parts() => SegmentedButton<bool>(
    showSelectedIcon: false,
    segments: const [
      ButtonSegment(value: false, label: _Part('Near here'), icon: Icon(Iconsax.location, size: 17)),
      ButtonSegment(value: true, label: _Part('Trip and map'), icon: Icon(Iconsax.map, size: 17)),
    ],
    selected: {_mapPart},
    onSelectionChanged: (v) {
      HapticFeedback.selectionClick();
      setState(() => _mapPart = v.first);
    },
  );

  Widget _kind(NearKind k) => _Tile(
    icon: k.icon,
    color: k.color,
    label: k.short,
    said: k.label,
    on: widget.near.containsKey(k),
    busy: widget.near.containsKey(k) && widget.near[k] == null,
    count: widget.near[k]?.places.length,
    onTap: () {
      HapticFeedback.selectionClick();
      _focus.unfocus();
      widget.onKind(k);
    },
  );

  List<Widget> _kinds() => [
    if (widget.used.isNotEmpty) ...[
      const PartTitle('Used lately'),
      _Grid([for (final k in widget.used) _kind(k)]),
    ],
    for (final (title, kinds) in _near) ...[
      PartTitle(title),
      _Grid([for (final k in kinds) _kind(k)]),
    ],
  ];

  List<Widget> _layers() {
    final l = widget.layers, n = widget.counts, main = AppColors.primary;
    final trip = [
      if (n.stops > 0)
        _Tile(
          icon: Iconsax.location,
          color: main,
          label: 'Stops',
          on: l.stops,
          count: n.stops,
          onTap: () => _set(l.copyWith(stops: !l.stops)),
        ),
      if (n.roads > 0)
        _Tile(
          icon: Iconsax.routing_2,
          color: main,
          label: 'Roads',
          on: l.roads,
          count: n.roads,
          onTap: () => _set(l.copyWith(roads: !l.roads)),
        ),
      if (n.done > 0)
        _Tile(
          icon: Iconsax.tick_circle,
          color: main,
          label: 'Done',
          on: l.done,
          count: n.done,
          onTap: () => _set(l.copyWith(done: !l.done)),
        ),
      if (n.saved > 0)
        _Tile(
          icon: Icons.bookmark_rounded,
          color: main,
          label: 'Saved',
          said: 'Saved places',
          on: l.saved,
          count: n.saved,
          onTap: () => _set(l.copyWith(saved: !l.saved)),
        ),
    ];
    return [
      if (trip.isNotEmpty) ...[const PartTitle('My trip'), _Grid(trip)],
      const PartTitle('Safety and people'),
      _Grid([
        _Tile(
          icon: Iconsax.warning_2,
          color: AppColors.warningText,
          label: 'Risk zones',
          on: l.zones,
          count: n.zones,
          onTap: () => _set(l.copyWith(zones: !l.zones)),
        ),
        _Tile(
          icon: Iconsax.info_circle,
          color: AppColors.textSecondary,
          label: 'To know',
          said: 'Good to know',
          on: l.notes,
          count: n.notes,
          onTap: () => _set(l.copyWith(notes: !l.notes)),
        ),
        _Tile(
          icon: Iconsax.people,
          color: main,
          label: 'My groups',
          said: 'People of my groups who share their location',
          on: l.people,
          busy: widget.onPeople == null,
          count: n.people,
          onTap: () {
            HapticFeedback.selectionClick();
            widget.onPeople?.call();
          },
        ),
      ]),
      if (widget.tonight != null && l.zones) ...[
        const SizedBox(height: AppSpacing.md),
        SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: false, label: _Part('Zones now'), icon: Icon(Iconsax.clock, size: 17)),
            ButtonSegment(value: true, label: _Part('Tonight'), icon: Icon(Iconsax.moon, size: 17)),
          ],
          selected: {widget.isTonight},
          onSelectionChanged: (v) {
            HapticFeedback.selectionClick();
            widget.onTonight?.call(v.first);
          },
        ),
      ],
      const PartTitle('Look'),
      _Grid([
        for (final (look, icon, label) in const [
          (MapLook.plain, Iconsax.map_1, 'Map'),
          (MapLook.satellite, Icons.satellite_alt_outlined, 'Satellite'),
          (MapLook.hills, Icons.terrain_outlined, 'Hills'),
        ])
          _Tile(
            icon: icon,
            color: main,
            label: label,
            on: l.look == look,
            onTap: () => _set(l.copyWith(look: look)),
          ),
        _Tile(
          icon: Icons.traffic_outlined,
          color: main,
          label: 'Traffic',
          on: l.traffic,
          onTap: () => _set(l.copyWith(traffic: !l.traffic)),
        ),
      ]),
    ];
  }

  static List<NearKind> _found(String words) {
    final q = words.trim().toLowerCase();
    bool fits(String text) => text.toLowerCase().split(' ').any((w) => w.startsWith(q)) || text.toLowerCase().startsWith(q);
    final named = [
      for (final k in NearKind.values)
        if (fits(k.label) || fits(k.short)) k,
    ];
    return [
      ...named,
      for (final k in NearKind.values)
        if (!named.contains(k) && (fits(k.words) || q.length > 3 && k.words.contains(q))) k,
    ];
  }

  List<Widget> _matches(String words) {
    final found = _found(words);
    return [
      if (found.isNotEmpty) _Grid([for (final k in found) _kind(k)]),
      const SizedBox(height: AppSpacing.md),
      _SearchRow(words: words, onTap: () => widget.onSearch(words)),
    ];
  }
}

/// Anything that is not one of the kinds: the map's own search looks for it.
class _SearchRow extends StatelessWidget {
  const _SearchRow({required this.words, required this.onTap});

  final String words;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: AppColors.surface,
    shape: RoundedRectangleBorder(borderRadius: AppRadii.lgAll),
    clipBehavior: Clip.antiAlias,
    child: ListTile(
      leading: IconDisc(Iconsax.search_normal, color: AppColors.primary, size: 36),
      title: Text(
        'Search "$words"',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      subtitle: const Text('Places by name'),
      trailing: Icon(Iconsax.arrow_right_3, size: 18, color: AppColors.textSecondary),
      onTap: onTap,
    ),
  );
}

/// The name of a half: on one line whatever the size of the letters.
class _Part extends StatelessWidget {
  const _Part(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => FittedBox(fit: BoxFit.scaleDown, child: Text(text, maxLines: 1));
}

/// Four in a row; three when the letters are large or the phone is narrow.
class _Grid extends StatelessWidget {
  const _Grid(this.tiles);

  final List<Widget> tiles;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final cols = box.maxWidth / MediaQuery.textScalerOf(context).scale(1) < 270 ? 3 : 4;
      final w = (box.maxWidth - AppSpacing.sm * (cols - 1)) / cols;
      return Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.sm,
        children: [for (final t in tiles) SizedBox(width: w, child: t)],
      );
    },
  );
}

/// One thing that can stand on the map. Its number tells how many there are.
class _Tile extends StatelessWidget {
  const _Tile({
    required this.icon,
    required this.color,
    required this.label,
    required this.on,
    required this.onTap,
    this.said,
    this.count,
    this.busy = false,
  });

  final IconData icon;
  final Color color;
  final String label;

  /// In full, for a screen reader.
  final String? said;
  final bool on, busy;
  final int? count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context), time = still ? Duration.zero : AppMotion.short;
    final name = said ?? label, n = count == null ? '' : ', $count';
    return Semantics(
      button: true,
      toggled: on,
      label: busy ? '$name, looking' : '$name$n',
      excludeSemantics: true,
      child: PressScale(
        child: AnimatedContainer(
          duration: time,
          decoration: BoxDecoration(
            color: on ? Color.alphaBlend(color.withValues(alpha: 0.12), AppColors.surface) : AppColors.surface,
            borderRadius: AppRadii.mdAll,
            border: Border.all(color: on ? color : AppColors.border.withValues(alpha: 0.6), width: on ? 1.5 : 1),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: AppRadii.mdAll,
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.md - 2, horizontal: 4),
                child: Column(
                  children: [
                    SizedBox(
                      width: 52,
                      height: 36,
                      child: Stack(
                        clipBehavior: Clip.none,
                        alignment: Alignment.center,
                        children: [
                          AnimatedContainer(
                            duration: time,
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(color: on ? color : color.withValues(alpha: 0.13), shape: BoxShape.circle),
                            child: Icon(icon, size: 18, color: on ? AppColors.surface : color),
                          ),
                          if (busy) SizedBox(width: 36, height: 36, child: CircularProgressIndicator(strokeWidth: 2.5, color: AppColors.surface)),
                          if (count case final n? when !busy)
                            Positioned(
                              right: 0,
                              top: -4,
                              child: Container(
                                constraints: const BoxConstraints(minWidth: 18),
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                decoration: BoxDecoration(
                                  color: AppColors.surface,
                                  borderRadius: AppRadii.pillAll,
                                  border: Border.all(color: on ? color : AppColors.border),
                                ),
                                child: Text(
                                  '$n',
                                  textAlign: TextAlign.center,
                                  textScaler: TextScaler.noScaling,
                                  style: TextStyle(fontSize: 10.5, height: 1.3, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The nearest of what was just asked for, one tap away from its card.
class _Latest extends StatelessWidget {
  const _Latest({required this.latest, required this.onTap});

  final (NearKind, NearPlace)? latest;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => AnimatedSize(
    duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.medium,
    curve: AppMotion.standard,
    alignment: Alignment.topCenter,
    child: latest == null
        ? const SizedBox(width: double.infinity)
        : Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: _row(context, latest!.$1, latest!.$2),
          ),
  );

  Widget _row(BuildContext context, NearKind kind, NearPlace p) {
    final open = p.opening(use24h: MediaQuery.alwaysUse24HourFormatOf(context));
    return Material(
      color: Color.alphaBlend(kind.color.withValues(alpha: 0.1), AppColors.surface),
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.lgAll,
        side: BorderSide(color: kind.color.withValues(alpha: 0.35)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm + 2),
          child: Row(
            children: [
              Icon(kind.icon, size: 20, color: kind.color),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      p.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14.5, height: 1.3, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                    ),
                    if ([?p.way, ?open] case final facts when facts.isNotEmpty)
                      Text(
                        facts.join('  ·  '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, height: 1.35, color: AppColors.textSecondary),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Icon(Iconsax.arrow_right_3, size: 18, color: AppColors.textSecondary),
            ],
          ),
        ),
      ),
    );
  }
}
