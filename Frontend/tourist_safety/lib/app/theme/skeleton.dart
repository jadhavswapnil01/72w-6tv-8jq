import 'package:material_ui/material_ui.dart';
import 'package:skeletonizer/skeletonizer.dart';

/// The app's loading skeleton: translucent bones in the theme's own ink, with a soft highlight
/// sweeping across them from right to left. It follows the app's theme (Skeletonizer on its own
/// follows the phone's, which painted dark bars on the light theme).
SkeletonizerConfigData skeletonConfig(ThemeData theme) {
  final colors = sweepColors(theme);
  return SkeletonizerConfigData(
    brightness: theme.brightness,
    effectResolver: (_) =>
        SweepEffect(base: colors.base, highlight: colors.highlight),
    justifyMultiLineText: false,
    textBorderRadius: TextBoneBorderRadius(BorderRadius.circular(6)),
    enableSwitchAnimation: true,
  );
}

/// The bones and the highlight for [theme].
({Color base, Color highlight}) sweepColors(ThemeData theme) {
  final ink = theme.colorScheme.onSurface;
  return theme.brightness == Brightness.dark
      ? (
          base: ink.withValues(alpha: 0.08),
          highlight: ink.withValues(alpha: 0.20),
        )
      : (
          base: ink.withValues(alpha: 0.08),
          highlight: ink.withValues(alpha: 0.02),
        );
}

/// For `MaterialApp.builder`: every skeleton below uses [skeletonConfig] of the app's theme.
Widget appSkeletons(BuildContext context, Widget? child) => SkeletonizerConfig(
  data: skeletonConfig(Theme.of(context)),
  child: child ?? const SizedBox.shrink(),
);

/// Where the highlight is at animation value [t], as a fraction of the width: past the right
/// edge at the start, past the left edge at the end.
double sweepOffset(double t) => 1 - t;

/// A highlight sweeping right to left across the bones.
class SweepEffect extends PaintingEffect {
  const SweepEffect({
    required this.base,
    required this.highlight,
    super.duration = const Duration(milliseconds: 1500),
  }) : super(lowerBound: -0.5, upperBound: 1.5);

  final Color base;
  final Color highlight;

  @override
  Paint createPaint(double t, Rect rect, TextDirection? textDirection) =>
      Paint()
        ..shader = LinearGradient(
          begin: const Alignment(-1, -0.3),
          end: const Alignment(1, 0.3),
          colors: [base, highlight, base],
          stops: const [0.3, 0.5, 0.7],
          transform: _Slide(sweepOffset(t)),
        ).createShader(rect);

  @override
  PaintingEffect lerp(PaintingEffect? other, double t) => other is SweepEffect
      ? SweepEffect(
          base: Color.lerp(base, other.base, t)!,
          highlight: Color.lerp(highlight, other.highlight, t)!,
          duration: duration,
        )
      : this;

  @override
  bool operator ==(Object other) =>
      other is SweepEffect &&
      other.base == base &&
      other.highlight == highlight &&
      other.duration == duration;

  @override
  int get hashCode => Object.hash(base, highlight, duration);
}

class _Slide extends GradientTransform {
  const _Slide(this.offset);

  final double offset;

  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) =>
      Matrix4.translationValues(bounds.width * offset, 0, 0);
}
