// lib/core/ui/glance.dart
//
// Show, then tell: the pieces that let a screen be taken in at a glance. A thing is an icon and a few
// words; numbers are tiles; long text sits behind "Read more" (presentation.dart InlineExpand) or
// "View details" (a quick card).
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/app/theme/tokens.dart';
import 'package:tourist_safety/utils/app_colors.dart';

/// An icon on a soft tinted square: the anchor of a point, a tile or a header.
class IconDisc extends StatelessWidget {
  const IconDisc(this.icon, {super.key, this.color, this.size = 32, this.iconSize});

  final IconData icon;
  final Color? color;
  final double size;
  final double? iconSize;

  @override
  Widget build(BuildContext context) {
    final c = color ?? AppColors.primary;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(size * 0.3),
      ),
      child: Icon(icon, size: iconSize ?? size * 0.56, color: c),
    );
  }
}

/// One key point: an icon and a short line (two lines at most).
class PointLine extends StatelessWidget {
  const PointLine({super.key, required this.icon, required this.text, this.color, this.maxLines = 2});

  final IconData icon;
  final String text;
  final Color? color;
  final int maxLines;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.sm + 2),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        IconDisc(icon, color: color, size: 28, iconSize: 15),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              text,
              maxLines: maxLines,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14, height: 1.35, color: AppColors.textPrimary),
            ),
          ),
        ),
      ],
    ),
  );
}

/// A number or a short fact as a tile: icon, small label, the value.
@immutable
class Glance {
  const Glance(this.icon, this.label, this.value, {this.color, this.wide = false});

  final IconData icon;
  final String label;
  final String value;
  final Color? color;

  /// Takes the whole row and up to three lines (a longer value, such as how to get there).
  final bool wide;
}

/// Glance tiles, two to a row (one when the space is narrow, or when a tile has no partner beside
/// it); a value longer than two lines is cut, so pass short values and keep the details elsewhere.
class GlanceGrid extends StatelessWidget {
  const GlanceGrid(this.items, {super.key});

  final List<Glance> items;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, box) {
        const gap = AppSpacing.sm;
        final cols = box.maxWidth < 280 ? 1 : 2;
        final w = (box.maxWidth - gap * (cols - 1)) / cols;
        // Two short tiles share a row; a tile with no partner beside it takes the whole row.
        final full = <bool>[];
        for (var i = 0; i < items.length;) {
          final pair = cols == 2 && !items[i].wide && i + 1 < items.length && !items[i + 1].wide;
          full.addAll(pair ? [false, false] : [true]);
          i += pair ? 2 : 1;
        }
        Widget tile(Glance g, {required bool wide}) => Container(
          width: wide ? box.maxWidth : w,
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: AppRadii.mdAll,
            border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              IconDisc(g.icon, color: g.color, size: 30, iconSize: 16),
              const SizedBox(width: AppSpacing.sm + 2),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      g.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      g.value,
                      maxLines: wide ? 3 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.3,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
        return Column(
          children: [
            for (var i = 0; i < items.length; i += full[i] ? 1 : 2) ...[
              if (i > 0) const SizedBox(height: gap),
              if (full[i])
                tile(items[i], wide: true)
              else
                // Both tiles of a row are as tall as the taller one.
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      tile(items[i], wide: false),
                      const SizedBox(width: gap),
                      tile(items[i + 1], wide: false),
                    ],
                  ),
                ),
            ],
          ],
        );
      },
    );
  }
}

/// A quiet link to the rest ("View details", "3 sources"), with a chevron.
class DetailsLink extends StatelessWidget {
  const DetailsLink({super.key, required this.label, required this.onTap, this.icon});

  final String label;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => TextButton(
    style: TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
      visualDensity: VisualDensity.compact,
    ),
    onPressed: onTap,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[Icon(icon, size: 15), const SizedBox(width: AppSpacing.xs + 2)],
        Text(label),
        const SizedBox(width: 2),
        const Icon(Iconsax.arrow_right_3, size: 14),
      ],
    ),
  );
}

/// How sure, as five small bars (filled up to [value], 0 to 1).
class SegmentMeter extends StatelessWidget {
  const SegmentMeter({super.key, required this.value, this.color, this.segments = 5});

  final double value;
  final Color? color;
  final int segments;

  @override
  Widget build(BuildContext context) {
    final c = color ?? AppColors.primary;
    final on = (value.clamp(0, 1) * segments).round().clamp(1, segments);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < segments; i++)
          Container(
            width: 7,
            height: 6.0 + i * 2.5,
            margin: const EdgeInsets.only(right: 2),
            decoration: BoxDecoration(
              color: i < on ? c : c.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
      ],
    );
  }
}
