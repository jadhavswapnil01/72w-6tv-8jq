// lib/widgets/location_accuracy_note.dart
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax/iconsax.dart';

import '../core/location/app_location.dart';
import '../core/location/location_capabilities.dart';
import '../core/location/location_service.dart' show LocationService;
import '../core/ui/presentation.dart';

/// One slim row with a signal-bars cue, shown only when the position is approximate or battery saver
/// is on: what it is ("Approximate · 2 km") and one optional tap for an exact fix. Tapping the row
/// explains why, in a small card. It never asks the user to turn GPS on; "Use GPS" is an offer.
class LocationAccuracyNote extends ConsumerStatefulWidget {
  const LocationAccuracyNote({super.key, required this.accuracyM, this.onUseGps});

  final double? accuracyM;

  /// Asks for the exact position (e.g. `AppLocation.exactOnce`). Null hides the button.
  final Future<void> Function()? onUseGps;

  @override
  ConsumerState<LocationAccuracyNote> createState() => _LocationAccuracyNoteState();
}

class _LocationAccuracyNoteState extends ConsumerState<LocationAccuracyNote> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: LocationService.instance.finding,
      builder: (context, search, _) => search == null ? _note(context) : _searching(context, search.words),
    );
  }

  /// GPS is listening: how well it knows the place so far.
  Widget _searching(BuildContext context, String words) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: scheme.secondaryContainer.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                words,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _note(BuildContext context) {
    final accuracy = widget.accuracyM;
    if (accuracy == null) return const SizedBox.shrink();
    final caps = ref.watch(locationCapabilitiesProvider).value ?? LocationCapabilities.unknown;
    final quality = qualityFor(accuracy);
    final approximate = quality == PositionQuality.approximate || quality == PositionQuality.coarse;
    if (!approximate && !caps.saverOn && !caps.approximateOnly) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final size = formatAccuracy(accuracy);
    final IconData icon;
    final String title;
    final String heading;
    final String detail;
    String? actionLabel;
    Future<void> Function()? action;

    if (caps.approximateOnly) {
      icon = Iconsax.radar_2;
      title = 'Approximate only · $size';
      heading = 'Approximate location only';
      detail = 'You allowed approximate location only, so Saarthi cannot see exactly where you are.';
      actionLabel = 'Allow precise';
      action = () async {
        await AppLocation.ensurePrecise();
        ref.invalidate(locationCapabilitiesProvider);
      };
    } else if (caps.saverOn) {
      icon = Iconsax.battery_3full;
      title = 'Battery saver · $size';
      heading = 'Battery saver is on';
      detail = switch (caps.saverReason) {
        SaverReason.lowBattery => 'On automatically: battery is low. Using cell towers and Wi-Fi; safety checks keep running.',
        SaverReason.powerSave => 'On automatically with your phone\'s battery saver. Using cell towers and Wi-Fi; safety checks keep running.',
        _ => 'Using cell towers and Wi-Fi to save battery; safety checks keep running.',
      };
    } else {
      icon = Iconsax.radar_2;
      title = 'Approximate · $size';
      heading = 'Approximate location';
      detail = 'Using cell towers to save battery. Turn on GPS for an exact position.';
    }
    if (action == null && widget.onUseGps != null && caps.locationOn) {
      actionLabel = 'Use GPS';
      action = widget.onUseGps;
    }

    final label = actionLabel;
    final run = action;
    final tint = scheme.onSecondaryContainer;
    return Semantics(
      container: true,
      button: true,
      label: '$title. $detail',
      onTapHint: 'Shows why, and how to get an exact position',
      child: Material(
        color: scheme.secondaryContainer.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _explain(
            heading: heading,
            icon: icon,
            size: size,
            quality: quality,
            detail: detail,
            actionLabel: label == 'Use GPS' ? 'Use GPS once' : label,
            action: run,
          ),
          child: Padding(
            padding: EdgeInsets.fromLTRB(12, 2, label == null ? 12 : 2, 2),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 40),
              child: LayoutBuilder(
                builder: (context, box) {
                  Widget? button;
                  if (label != null && run != null) {
                    if (_busy) {
                      button = const Padding(
                        padding: EdgeInsets.all(12),
                        child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                      );
                    } else if (box.maxWidth - 120 < _buttonWidth(context, label)) {
                      // Large text or a narrow phone: the offer becomes an icon, so the words keep their room.
                      button = IconButton(
                        tooltip: label == 'Use GPS' ? 'Use GPS once' : label,
                        icon: Icon(label == 'Use GPS' ? Icons.gps_fixed_rounded : Iconsax.location_tick, size: 20),
                        color: scheme.primary,
                        onPressed: () => _run(run),
                      );
                    } else {
                      button = TextButton(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          minimumSize: const Size(48, 36),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        onPressed: () => _run(run),
                        child: Text(label),
                      );
                    }
                  }
                  return Row(
                    children: [
                      Icon(icon, size: 16, color: tint),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
                              ),
                            ),
                            const SizedBox(width: 8),
                            _QualityBars(quality: quality, color: tint),
                          ],
                        ),
                      ),
                      ?button,
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Why the position is approximate, with the same offer as the row, in a small card.
  void _explain({
    required String heading,
    required IconData icon,
    required String size,
    required PositionQuality quality,
    required String detail,
    String? actionLabel,
    Future<void> Function()? action,
  }) {
    showQuickCard<void>(
      context,
      builder: (sheet) {
        final theme = Theme.of(sheet);
        final scheme = theme.colorScheme;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 22, color: scheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(heading, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Center(child: _AccuracyCircle(accuracyM: widget.accuracyM ?? 0, color: scheme.primary)),
            const SizedBox(height: 12),
            Row(
              children: [
                _QualityBars(quality: quality, color: scheme.onSurfaceVariant),
                const SizedBox(width: 8),
                Text('Accurate to about $size', style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
              ],
            ),
            const SizedBox(height: 8),
            Text(detail, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant, height: 1.45)),
            if (actionLabel != null && action != null) ...[
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: FilledButton.tonal(
                  onPressed: () {
                    Navigator.pop(sheet);
                    _run(action);
                  },
                  child: Text(actionLabel),
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  double _buttonWidth(BuildContext context, String label) {
    final painter = TextPainter(
      text: TextSpan(text: label, style: Theme.of(context).textTheme.labelLarge),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
      textDirection: Directionality.of(context),
    )..layout();
    final w = painter.width + 20; // the compact button's padding
    painter.dispose();
    return w;
  }
}

/// Where you are, drawn as the circle the phone can only promise: the dot is the best guess, the ring is how
/// far off it may be (to scale against a 50 m reference ring, so a wide circle is plainly wide).
class _AccuracyCircle extends StatelessWidget {
  const _AccuracyCircle({required this.accuracyM, required this.color});

  final double accuracyM;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Position accurate to about ${formatAccuracy(accuracyM)}',
      excludeSemantics: true,
      child: SizedBox(
        width: 132,
        height: 132,
        child: CustomPaint(painter: _AccuracyPainter(accuracyM, color, Theme.of(context).colorScheme.outlineVariant)),
      ),
    );
  }
}

class _AccuracyPainter extends CustomPainter {
  _AccuracyPainter(this.accuracyM, this.color, this.guide);

  final double accuracyM;
  final Color color;
  final Color guide;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final max = size.width / 2 - 2;
    // 50 m is a good GPS fix: that ring is the yardstick, the accuracy ring grows past it up to the edge.
    final yard = max * 0.22;
    final r = (yard * (accuracyM / 50)).clamp(yard * 0.6, max);
    canvas.drawCircle(c, yard, Paint()..color = guide..style = PaintingStyle.stroke..strokeWidth = 1);
    canvas.drawCircle(c, r, Paint()..color = color.withValues(alpha: 0.14));
    canvas.drawCircle(c, r, Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = 2);
    canvas.drawCircle(c, 5, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_AccuracyPainter old) => old.accuracyM != accuracyM || old.color != color;
}

/// Four bars, as many filled as the position is good: exact 4, good 3, approximate 2, coarse 1.
class _QualityBars extends StatelessWidget {
  const _QualityBars({required this.quality, required this.color});

  final PositionQuality quality;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final filled = switch (quality) {
      PositionQuality.exact => 4,
      PositionQuality.good => 3,
      PositionQuality.approximate => 2,
      PositionQuality.coarse => 1,
    };
    return ExcludeSemantics(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var i = 0; i < 4; i++)
            Container(
              width: 3,
              height: 5.0 + i * 3,
              margin: const EdgeInsets.only(right: 2),
              decoration: BoxDecoration(
                color: color.withValues(alpha: i < filled ? 0.9 : 0.25),
                borderRadius: BorderRadius.circular(1),
              ),
            ),
        ],
      ),
    );
  }
}
