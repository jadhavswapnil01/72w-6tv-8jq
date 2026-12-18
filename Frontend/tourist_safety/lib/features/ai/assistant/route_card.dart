import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import 'package:go_router/go_router.dart';

import '../../../app/routes.dart';
import '../../../app/theme/tokens.dart';
import '../../../utils/app_colors.dart';
import '../../../utils/theme_manager.dart';
import '../../map/shown_route.dart';
import '../../map/zone_sheet.dart' show zoneColor;
import '../../map/zones_v2.dart' show ZoneLevel;

/// One way to go, as the server sent it.
@immutable
class RouteOption {
  const RouteOption({
    required this.label,
    required this.minutes,
    required this.km,
    required this.line,
    required this.zones,
    this.via,
  });

  factory RouteOption.fromJson(Map<String, Object?> j) => RouteOption(
    label: '${j['label'] ?? 'Route'}',
    minutes: (j['minutes'] as num?)?.toInt() ?? 0,
    km: (j['km'] as num?)?.toDouble() ?? 0,
    line: [
      for (final p in (j['line'] as List? ?? const []).whereType<List>())
        if (p.length >= 2 && p[0] is num && p[1] is num)
          LatLng((p[0] as num).toDouble(), (p[1] as num).toDouble()),
    ],
    zones: [
      for (final z in (j['zones'] as List? ?? const []).whereType<Map>())
        (
          title: '${z['title'] ?? ''}',
          level: ZoneLevel.parse(z['level']),
          metres: (z['metres'] as num?)?.toInt() ?? 0,
        ),
    ],
    via: switch (j['via']) {
      [final num a, final num b, ...] => LatLng(a.toDouble(), b.toDouble()),
      _ => null,
    },
  );

  final String label;
  final int minutes;
  final double km;
  final List<LatLng> line;
  final List<({String title, ZoneLevel? level, int metres})> zones;

  /// The waypoint that makes Maps take this way (a detour around a zone).
  final LatLng? via;
}

/// Ways to go compared by the risk zones they pass at that hour, safest first: a map with every
/// way (the chosen one bold), one row per way, and a button that opens Maps along the chosen way.
class RouteCompareCard extends StatefulWidget {
  const RouteCompareCard({super.key, required this.card, this.showMap = true});

  final Map<String, Object?> card;

  /// Off in widget tests, where the native map cannot draw.
  @visibleForTesting
  final bool showMap;

  @override
  State<RouteCompareCard> createState() => _RouteCompareCardState();
}

class _RouteCompareCardState extends State<RouteCompareCard> {
  int _chosen = 0;
  static Future<String?>? _style;
  static bool? _styleDark;

  late final List<RouteOption> _routes = [
    for (final r
        in (widget.card['routes'] as List? ?? const []).whereType<Map>())
      RouteOption.fromJson(r.cast<String, Object?>()),
  ];

  static Future<String?> _loadStyle() {
    final dark = ThemeManager().isDarkMode;
    if (_style == null || _styleDark != dark) {
      _styleDark = dark;
      _style = rootBundle
          .loadString(
            dark ? 'assets/map_style_dark.json' : 'assets/map_style.json',
          )
          .then<String?>((s) => s, onError: (_) => null);
    }
    return _style!;
  }

  LatLng? _point(String key) {
    final m = widget.card[key];
    return m is Map && m['lat'] is num && m['lng'] is num
        ? LatLng((m['lat'] as num).toDouble(), (m['lng'] as num).toDouble())
        : null;
  }

  CameraPosition _camera() {
    final pts = [for (final r in _routes) ...r.line];
    if (pts.isEmpty) {
      return const CameraPosition(target: LatLng(20.6, 78.9), zoom: 5);
    }
    final lats = pts.map((p) => p.latitude), lngs = pts.map((p) => p.longitude);
    final (s, n, w, e) = (
      lats.reduce(math.min),
      lats.reduce(math.max),
      lngs.reduce(math.min),
      lngs.reduce(math.max),
    );
    final span = math.max(math.max(n - s, e - w), 0.004);
    final zoom = (math.log(360 / (span * 1.5)) / math.ln2).clamp(8.0, 16.5);
    return CameraPosition(target: LatLng((s + n) / 2, (w + e) / 2), zoom: zoom);
  }

  ShownRoute? _shown() {
    final d = _point('dest');
    if (d == null) return null;
    final r = _routes[_chosen];
    final name = (widget.card['dest'] as Map?)?['label'];
    return ShownRoute(
      label: r.label,
      minutes: r.minutes,
      km: r.km,
      line: r.line,
      destination: (
        at: d,
        name: name is String && name.isNotEmpty ? name : 'there',
      ),
      origin: _point('origin'),
      via: r.via,
      mode: '${widget.card['mode'] ?? 'walk'}',
      zones: r.zones.length,
      clear: r.zones.every(
        (z) => z.level == null || z.level!.index < ZoneLevel.avoid.index,
      ),
    );
  }

  Future<void> _go() async => _shown()?.openInMaps();

  /// Draws the chosen way on the main map (with a chip to start it), and goes there.
  void _onMap() {
    final r = _shown();
    if (r == null) return;
    HapticFeedback.selectionClick();
    ShownRoute.current.value = r;
    GoRouter.of(context).go(Routes.map);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (_routes.isEmpty) return const SizedBox.shrink();
    final o = _point('origin'), d = _point('dest');
    final destLabel = (widget.card['dest'] as Map?)?['label'];
    return Container(
      margin: const EdgeInsets.only(top: AppSpacing.sm),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: AppRadii.lgAll,
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.showMap)
            SizedBox(
              height: 180,
              child: FutureBuilder<String?>(
                future: _loadStyle(),
                builder: (context, snap) => GoogleMap(
                  initialCameraPosition: _camera(),
                  liteModeEnabled: true,
                  style: snap.data,
                  mapToolbarEnabled: false,
                  zoomControlsEnabled: false,
                  myLocationButtonEnabled: false,
                  polylines: {
                    for (final (i, r) in _routes.indexed)
                      if (i != _chosen)
                        Polyline(
                          polylineId: PolylineId('r$i'),
                          points: r.line,
                          width: 4,
                          color: AppColors.textSecondary.withValues(
                            alpha: 0.55,
                          ),
                        ),
                    Polyline(
                      polylineId: const PolylineId('chosen'),
                      points: _routes[_chosen].line,
                      width: 6,
                      zIndex: 2,
                      color: AppColors.primary,
                    ),
                  },
                  markers: {
                    if (o != null)
                      Marker(
                        markerId: const MarkerId('o'),
                        position: o,
                        icon: BitmapDescriptor.defaultMarkerWithHue(
                          BitmapDescriptor.hueAzure,
                        ),
                      ),
                    if (d != null)
                      Marker(markerId: const MarkerId('d'), position: d),
                  },
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.md,
              AppSpacing.md,
              AppSpacing.xs,
            ),
            child: Text(
              destLabel is String && destLabel.isNotEmpty
                  ? 'Ways to $destLabel'
                  : 'Ways to go',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
          ),
          for (final (i, r) in _routes.indexed)
            _RouteRow(
              route: r,
              chosen: i == _chosen,
              onTap: () => setState(() => _chosen = i),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.xs,
              AppSpacing.md,
              AppSpacing.md,
            ),
            child: Row(
              children: [
                OutlinedButton.icon(
                  onPressed: _onMap,
                  icon: const Icon(Iconsax.map_1, size: 18),
                  label: const Text('On map'),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _go,
                    icon: const Icon(Iconsax.routing_2, size: 18),
                    label: Text(
                      'Go: ${_routes[_chosen].label.toLowerCase()}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RouteRow extends StatelessWidget {
  const _RouteRow({
    required this.route,
    required this.chosen,
    required this.onTap,
  });

  final RouteOption route;
  final bool chosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final worst = route.zones
        .map((z) => z.level)
        .whereType<ZoneLevel>()
        .fold<ZoneLevel?>(
          null,
          (a, b) => a == null || b.index > a.index ? b : a,
        );
    final clear = route.zones.isEmpty;
    final tint = clear ? AppColors.successText : zoneColor(worst);
    return Semantics(
      button: true,
      selected: chosen,
      label:
          '${route.label}, ${route.minutes} minutes, ${route.km} km, '
          '${clear ? 'no risk zones' : 'passes ${route.zones.map((z) => z.title).join(', ')}'}',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: Container(
          margin: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm,
            vertical: 2,
          ),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm,
            vertical: AppSpacing.sm,
          ),
          decoration: BoxDecoration(
            color: chosen ? AppColors.primary.withValues(alpha: 0.08) : null,
            borderRadius: AppRadii.mdAll,
            border: Border.all(
              color: chosen
                  ? AppColors.primary.withValues(alpha: 0.5)
                  : Colors.transparent,
            ),
          ),
          child: Row(
            children: [
              Icon(
                clear
                    ? Icons.verified_user_outlined
                    : Icons.warning_amber_rounded,
                color: tint,
                size: 22,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      route.label,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    Text(
                      clear
                          ? 'No risk zones on the way'
                          : '${worst?.label ?? 'Careful'}: ${route.zones.first.title}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: clear ? AppColors.successText : tint,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '${route.minutes} min',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  Text(
                    '${route.km} km',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
