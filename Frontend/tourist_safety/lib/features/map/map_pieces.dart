// lib/features/map/map_pieces.dart
//
// The small things that float over the map: the search bar, the chips, what the zone colours mean, an alert's card.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/places/places_client.dart' show PlaceSuggestion;
import '../../core/ui/glance.dart';
import '../../core/ui/presentation.dart';
import '../../utils/app_colors.dart';
import '../feedback/helpful_bar.dart';
import '../feedback/thumbs.dart';
import '../home/home_alerts.dart' show AlertLevel, HomeAlert, alertLevelOfRisk;
import 'saved_list.dart';
import 'saved_places.dart';
import 'shown_route.dart';
import 'zone_sheet.dart' show pastColor;

/// Search for a place by name; the results stand under the field.
class MapSearchBar extends StatelessWidget {
  const MapSearchBar({
    super.key,
    required this.controller,
    required this.onChanged,
    required this.searching,
    required this.suggestions,
    required this.onPick,
    required this.onCancel,
    this.saved = const [],
    this.onSaved,
    this.onAllSaved,
  });

  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final bool searching;
  final List<PlaceSuggestion> suggestions;
  final ValueChanged<PlaceSuggestion> onPick;
  final VoidCallback onCancel;

  /// Kept for later: offered before anything is typed.
  final List<SavedPlace> saved;
  final ValueChanged<SavedPlace>? onSaved;
  final VoidCallback? onAllSaved;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget card(Widget child) => Material(
      color: scheme.surface,
      elevation: 6,
      shadowColor: Colors.black45,
      borderRadius: AppRadii.lgAll,
      clipBehavior: Clip.antiAlias,
      child: child,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        card(
          Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
                child: Row(
                  children: [
                    IconButton(tooltip: 'Back', onPressed: onCancel, icon: const Icon(Icons.arrow_back)),
                    Expanded(
                      child: TextField(
                        controller: controller,
                        onChanged: onChanged,
                        autofocus: true,
                        textInputAction: TextInputAction.search,
                        style: TextStyle(fontSize: 16, color: AppColors.textPrimary),
                        decoration: InputDecoration(
                          hintText: 'Search for a place',
                          hintStyle: TextStyle(color: AppColors.textHint, fontSize: 16),
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          filled: false,
                          contentPadding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
                        ),
                      ),
                    ),
                    if (searching)
                      const Padding(
                        padding: EdgeInsets.all(14),
                        child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                      )
                    else if (controller.text.isNotEmpty)
                      IconButton(
                        tooltip: 'Clear search',
                        onPressed: () {
                          controller.clear();
                          onChanged('');
                        },
                        icon: Icon(Icons.close, color: AppColors.textSecondary),
                      ),
                  ],
                ),
              ),
              if (suggestions.isNotEmpty) ...[
                Divider(height: 1, color: scheme.outlineVariant.withValues(alpha: 0.5)),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 320),
                  child: ListView.builder(
                    shrinkWrap: true,
                    padding: EdgeInsets.zero,
                    itemCount: suggestions.length,
                    itemBuilder: (context, i) {
                      final s = suggestions[i];
                      return InkWell(
                        onTap: () => onPick(s),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.md),
                          child: Row(
                            children: [
                              const IconDisc(Iconsax.location, size: 34),
                              const SizedBox(width: AppSpacing.md),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      s.primaryText,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                                    ),
                                    if (s.secondaryText.isNotEmpty)
                                      Text(
                                        s.secondaryText,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ],
          ),
        ),
        if (controller.text.isEmpty && suggestions.isEmpty && saved.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.md),
            child: card(
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.xs, AppSpacing.xs, 0),
                    child: Row(
                      children: [
                        const Expanded(child: Text('Saved', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800))),
                        TextButton(onPressed: onAllSaved, child: Text(saved.length > 3 ? 'See all ${saved.length}' : 'See all')),
                      ],
                    ),
                  ),
                  for (final p in saved.take(3)) SavedRow(place: p, note: p.city, onTap: () => onSaved?.call(p)),
                  const SizedBox(height: AppSpacing.sm),
                ],
              ),
            ),
          ),
        if (controller.text.isEmpty && suggestions.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.md),
            child: card(
              const Padding(
                padding: EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.md, AppSpacing.xxs),
                child: PointLine(
                  icon: Icons.touch_app_outlined,
                  text: 'Or go back and hold any spot on the map to add it',
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// The colour of an alert's circle. High and critical are both "high", exactly as on Home.
Color alertColor(AlertLevel l) => switch (l) {
  AlertLevel.high => Colors.red,
  AlertLevel.medium => Colors.orange,
  AlertLevel.low => Colors.yellow.shade700,
};

/// What the colours on the map mean.
Future<void> showZoneLegend(BuildContext context) => showQuickCard<void>(
  context,
  builder: (_) {
    Widget row(Color c, String name, String what) => Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md),
      child: Row(
        children: [
          Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: c.withValues(alpha: 0.25),
              border: Border.all(color: c, width: 2),
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          SizedBox(
            width: 70,
            child: Text(name, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
          ),
          Expanded(
            child: Text(what, style: TextStyle(fontSize: 14, color: AppColors.textSecondary)),
          ),
        ],
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Coloured areas', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
        const SizedBox(height: 2),
        Text(
          'Trouble was reported there, in the news or by travellers.',
          style: TextStyle(fontSize: 13.5, height: 1.35, color: AppColors.textSecondary),
        ),
        row(alertColor(AlertLevel.high), 'Red', 'Keep away if you can'),
        row(alertColor(AlertLevel.medium), 'Orange', 'Take care'),
        row(alertColor(AlertLevel.low), 'Yellow', 'Good to know'),
        row(pastColor, 'Grey', 'Happened once and is over'),
        const SizedBox(height: AppSpacing.md),
        const PointLine(icon: Icons.touch_app_outlined, text: 'Tap an area to see what happened and when'),
      ],
    );
  },
);

/// An alert drawn as a circle: an authority's, or one kept from an older server. Zones with a shape open their own sheet.
class ZoneAlertCard extends StatelessWidget {
  final Map<String, dynamic> geofence;
  final double? distanceMeters; // to the zone's edge, negative = inside
  final VoidCallback onClose;

  const ZoneAlertCard({super.key, required this.geofence, required this.onClose, this.distanceMeters});

  @override
  Widget build(BuildContext context) {
    final alert = HomeAlert.fromRow(geofence);
    final level = alertLevelOfRisk(geofence['risk_level']);
    final authority = alert?.fromAuthority ?? false;
    final (Color color, IconData icon, String label) = switch (level) {
      AlertLevel.high => (AppColors.error, Iconsax.danger, 'High'),
      AlertLevel.medium => (AppColors.warning, Iconsax.warning_2, 'Medium'),
      AlertLevel.low => (AppColors.info, Iconsax.info_circle, 'Low'),
    };
    final title = alert?.title ?? (geofence['title'] as String? ?? 'Danger zone');
    final city = (geofence['city'] as String?) ?? '';
    final details = alert?.summary ?? '';
    final severity = (((geofence['severity_score'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0)).toDouble();
    final radius = (geofence['radius'] as num?)?.toInt();

    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(24),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.1), blurRadius: 30, offset: const Offset(0, 10))],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: color.withValues(alpha: 0.1), shape: BoxShape.circle),
                child: Icon(icon, color: color, size: 24),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                    ),
                    Text(
                      '${city.isEmpty ? '' : '$city • '}$label risk${authority ? ' • Authority' : ''}',
                      style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Close',
                onPressed: onClose,
                icon: const Icon(Icons.close),
                style: IconButton.styleFrom(backgroundColor: AppColors.surfaceVariant),
              ),
            ],
          ),
          if (distanceMeters != null) ...[
            const SizedBox(height: 16),
            Row(
              children: [
                Icon(Iconsax.routing, size: 18, color: color),
                const SizedBox(width: 8),
                Text(
                  distanceMeters! <= 0
                      ? 'You are inside this zone'
                      : distanceMeters! < 1000
                      ? 'You are ${distanceMeters!.round()} m from this zone'
                      : 'You are ${(distanceMeters! / 1000).toStringAsFixed(1)} km from this zone',
                  style: TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.w600, fontSize: 14),
                ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          if (!authority)
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: color.withValues(alpha: 0.3), width: 2),
              ),
              child: Row(
                children: [
                  CircularProgressIndicator(
                    value: severity,
                    backgroundColor: color.withValues(alpha: 0.2),
                    valueColor: AlwaysStoppedAnimation(color),
                    strokeWidth: 6,
                  ),
                  const SizedBox(width: 16),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Severity score',
                        style: TextStyle(color: AppColors.textSecondary, fontSize: 12, fontWeight: FontWeight.w500),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${(severity * 100).round()}%',
                        style: TextStyle(color: color, fontSize: 24, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          if (details.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(
              authority ? 'Details' : 'Why this zone was created',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
            ),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: AppColors.surfaceVariant, borderRadius: BorderRadius.circular(12)),
              child: Text(details, style: TextStyle(color: AppColors.textPrimary, fontSize: 14, height: 1.5)),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 16,
            runSpacing: 4,
            children: [
              if (radius != null && radius > 0) _meta(Iconsax.radar_2, 'About $radius m around the spot'),
              if (alert?.issued != null) _meta(Iconsax.clock, 'Issued ${_ago(alert!.issued!)}'),
              if (alert?.expires != null)
                _meta(Iconsax.timer_1, 'Until ${DateFormat('d MMM, HH:mm').format(alert!.expires!.toLocal())}'),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: onClose,
              style: FilledButton.styleFrom(
                backgroundColor: color,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: const Text('Got it'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _meta(IconData icon, String text) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 14, color: AppColors.textSecondary),
      const SizedBox(width: 6),
      Text(text, style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
    ],
  );

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.isNegative || d.inMinutes < 1) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes}m ago';
    if (d.inHours < 24) return '${d.inHours}h ago';
    return '${d.inDays}d ago';
  }
}

class LayersLoadingPill extends StatelessWidget {
  const LayersLoadingPill({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(999),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.15), blurRadius: 8, offset: const Offset(0, 2))],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2, color: theme.colorScheme.primary),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              'Loading your trip and risk zones',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium,
            ),
          ),
        ],
      ),
    );
  }
}

/// A small pill button for a floating bar: an icon and a short word, as tall as a chip (36 dp) with a
/// 48 dp touch target.
class BarPill extends StatelessWidget {
  const BarPill({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.tonal = false,
    this.semanticLabel,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool tonal;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = tonal ? scheme.secondaryContainer : scheme.primary;
    final fg = tonal ? scheme.onSecondaryContainer : scheme.onPrimary;
    return Semantics(
      button: true,
      label: semanticLabel ?? label,
      excludeSemantics: true,
      child: SizedBox(
        height: 48,
        // widthFactor 1: in the bar's Row the width is unbounded, and a plain Center would ask for all of it.
        child: Center(
          widthFactor: 1,
          child: Material(
            color: bg,
            shape: const StadiumBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () {
                HapticFeedback.selectionClick();
                onTap();
              },
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 7, 14, 7),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 16, color: fg),
                    const SizedBox(width: 4),
                    Text(
                      label,
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(color: fg, fontWeight: FontWeight.w700),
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

/// The hour that "tonight" means for the zones; null once it is evening already.
DateTime? zonesTonight(DateTime now) => now.hour < 21 ? DateTime(now.year, now.month, now.day, 22) : null;

/// "See the zones as they will be": now, in 3 hours, tonight, tomorrow morning. Zones v2 change with the time of day (a
/// market that is risky after dark, a rally from 4 pm). Small until it is touched; then it opens sideways, and closes by
/// itself when nobody has touched it for three seconds.
class ZoneTimeButton extends StatefulWidget {
  const ZoneTimeButton({super.key, required this.selected, required this.onSelected});

  /// Null: now.
  final DateTime? selected;
  final ValueChanged<DateTime?> onSelected;

  @override
  State<ZoneTimeButton> createState() => _ZoneTimeButtonState();
}

class _ZoneTimeButtonState extends State<ZoneTimeButton> {
  static const _stays = Duration(seconds: 3);

  bool _open = false;
  Timer? _closing;

  @override
  void dispose() {
    _closing?.cancel();
    super.dispose();
  }

  void _touched() {
    _closing?.cancel();
    if (!_open || MediaQuery.accessibleNavigationOf(context)) return;
    _closing = Timer(_stays, () {
      if (mounted) setState(() => _open = false);
    });
  }

  void _toggle() {
    HapticFeedback.selectionClick();
    setState(() => _open = !_open);
    _touched();
  }

  /// The word in the open row, the words when it stands alone, and the time.
  List<(String, String, DateTime?)> get _options {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return [
      ('Now', 'Now', null),
      ('In 3 hrs', 'In 3 hours', now.add(const Duration(hours: 3))),
      if (zonesTonight(now) case final t?) ('Tonight', 'Tonight', t),
      ('Tomorrow', 'Tomorrow 9 am', today.add(const Duration(days: 1, hours: 9))),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final selected = widget.selected;
    final options = _options;
    final chosen = options.indexWhere(
      (o) => selected == null ? o.$3 == null : o.$3 != null && o.$3!.difference(selected).inMinutes.abs() < 20,
    );
    final label = chosen >= 0 ? options[chosen].$2 : DateFormat('EEE h:mm a').format(selected!);
    final later = selected != null;

    Widget choice(String text, String said, {required bool on, required VoidCallback onTap}) => Semantics(
      button: true,
      selected: on,
      label: 'Show zones ${said.toLowerCase()}',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: AppRadii.pillAll,
        onTap: onTap,
        child: AnimatedContainer(
          duration: AppMotion.short,
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          decoration: BoxDecoration(color: on ? AppColors.primary : Colors.transparent, borderRadius: AppRadii.pillAll),
          child: Text(
            text,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.2,
              fontWeight: FontWeight.w600,
              color: on ? AppColors.onPrimary : AppColors.textPrimary,
            ),
          ),
        ),
      ),
    );

    final small = Semantics(
      button: true,
      label: 'Zones are shown for $label. Choose another time.',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: AppRadii.pillAll,
        onTap: _toggle,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(9, 7, 7, 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Iconsax.clock, size: 16, color: later ? AppColors.primary : AppColors.textSecondary),
              if (!_open) ...[
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.2,
                    fontWeight: FontWeight.w700,
                    color: later ? AppColors.primary : AppColors.textPrimary,
                  ),
                ),
                Icon(Icons.chevron_right_rounded, size: 16, color: AppColors.textSecondary),
              ],
            ],
          ),
        ),
      ),
    );

    return Listener(
      onPointerDown: (_) => _touched(),
      onPointerUp: (_) => _touched(),
      child: Material(
        color: scheme.surface.withValues(alpha: 0.97),
        elevation: 2,
        shadowColor: const Color(0x33000000),
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.pillAll,
          side: BorderSide(color: later ? AppColors.primary.withValues(alpha: 0.5) : Colors.transparent),
        ),
        clipBehavior: Clip.antiAlias,
        child: AnimatedSize(
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.medium,
          curve: AppMotion.standard,
          alignment: Alignment.centerLeft,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                small,
                if (_open)
                  for (final (i, (text, said, time)) in options.indexed)
                    choice(
                      text,
                      said,
                      on: i == chosen,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        widget.onSelected(time);
                      },
                    ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The way chosen in chat, on the map: where to, time and distance, whether it passes risk zones, and Google Maps
/// along this way. Closing it takes the line off the map.
class ShownRouteChip extends StatelessWidget {
  const ShownRouteChip({super.key, required this.route, required this.onClose});

  final ShownRoute route;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = route.clear ? AppColors.success : AppColors.warning;
    final several = route.stops.length > 1;
    final facts = [
      if (several) '${route.stops.length} places',
      if (route.minutes case final m?) m < 60 ? '$m min' : '${m ~/ 60} h${m % 60 == 0 ? '' : ' ${m % 60} min'}',
      if (route.km case final km?) '${km.toStringAsFixed(km < 10 ? 1 : 0)} km',
      if (!several)
        route.zones == 0 ? 'no risk zones' : '${route.zones} zone${route.zones == 1 ? '' : 's'} on the way',
    ].join(' · ');
    return Material(
      color: scheme.surface,
      elevation: 3,
      shadowColor: Colors.black26,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    several || !route.clear ? Iconsax.routing : Iconsax.shield_tick,
                    size: 18,
                    color: color,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        several ? route.label : '${route.label} to ${route.destination.name}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                      ),
                      Text(
                        facts,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Close route',
                  visualDensity: VisualDensity.compact,
                  onPressed: onClose,
                  icon: const Icon(Icons.close, size: 18),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: () => unawaited(route.openInMaps()),
                    icon: const Icon(Iconsax.export_3, size: 16),
                    label: const Text('Open in Google Maps'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(38),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: RoundedRectangleBorder(borderRadius: AppRadii.mdAll),
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                HelpfulBar(
                  place: SmartPlace.directions,
                  subject: '${route.label}.${route.destination.name}.${route.minutes}.${route.km?.round()}',
                  shown: () => {
                    'way': route.label,
                    'to': route.destination.name,
                    'mode': route.mode,
                    'minutes': route.minutes,
                    'km': route.km,
                    'zones': route.zones,
                    'stops': [for (final s in route.stops) s.name],
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
