// lib/features/map/map_days.dart
//
// The days of the trip in one slim strip over the map: all of them, or one whose places and roads stand out.
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../utils/app_colors.dart';
import '../trips/trip_sections.dart' show dayMeant;

class MapDays extends StatefulWidget {
  const MapDays({super.key, required this.days, required this.picked, required this.onPick, this.now});

  /// The days with something on the map, in order.
  final List<DateTime> days;

  /// Null: the whole trip.
  final DateTime? picked;
  final ValueChanged<DateTime?> onPick;
  final DateTime? now;

  static const height = 36.0;

  @override
  State<MapDays> createState() => _MapDaysState();
}

class _MapDaysState extends State<MapDays> {
  final _keys = <DateTime?, GlobalKey>{};

  /// As the trip page counts: at two in the night it is still the day before.
  DateTime get _today => dayMeant(widget.now ?? DateTime.now());

  @override
  void initState() {
    super.initState();
    // Somebody in the middle of a long trip sees today, not its first days.
    _bring(widget.picked ?? widget.days.where((d) => !d.isBefore(_today)).firstOrNull, at: 0.35);
  }

  @override
  void didUpdateWidget(MapDays old) {
    super.didUpdateWidget(old);
    if (old.picked != widget.picked) _bring(widget.picked, by: AppMotion.medium);
  }

  void _bring(DateTime? day, {Duration by = Duration.zero, double at = 0.5}) => WidgetsBinding.instance.addPostFrameCallback((_) {
    final on = _keys[day]?.currentContext;
    if (!mounted || day == null || on == null) return;
    final still = MediaQuery.disableAnimationsOf(context);
    Scrollable.ensureVisible(on, alignment: at, duration: still ? Duration.zero : by, curve: AppMotion.standard);
  });

  @override
  Widget build(BuildContext context) => MediaQuery.withClampedTextScaling(
    maxScaleFactor: 1.3,
    child: Material(
      color: AppColors.surface,
      elevation: 2,
      shadowColor: Colors.black54,
      borderRadius: BorderRadius.circular(MapDays.height / 2),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        height: MapDays.height,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(padding: const EdgeInsets.all(3), child: _part(null)),
            Flexible(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(0, 3, 3, 3),
                child: Row(mainAxisSize: MainAxisSize.min, children: [for (final d in widget.days) _part(d)]),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _part(DateTime? d) {
    final on = d == widget.picked, today = d == _today, behind = d != null && d.isBefore(_today);
    final ink = on
        ? AppColors.onPrimary
        : behind
        ? AppColors.textSecondary
        : AppColors.textPrimary;
    return Semantics(
      key: _keys.putIfAbsent(d, GlobalKey.new),
      button: true,
      selected: on,
      label: d == null ? 'The whole trip' : '${DateFormat('EEEE d MMMM').format(d)}${today ? ', today' : ''}',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(MapDays.height / 2),
        onTap: () {
          if (on && d == null) return;
          HapticFeedback.selectionClick();
          widget.onPick(on ? null : d);
        },
        child: AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.short,
          curve: AppMotion.standard,
          height: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: on ? AppColors.primary : AppColors.primary.withValues(alpha: 0),
            borderRadius: BorderRadius.circular(MapDays.height / 2),
          ),
          child: Text(
            d == null ? 'All' : (today ? 'Today' : DateFormat('EEE d').format(d)),
            maxLines: 1,
            style: TextStyle(fontSize: 13, height: 1.1, fontWeight: on || today ? FontWeight.w700 : FontWeight.w600, color: ink),
          ),
        ),
      ),
    );
  }
}
