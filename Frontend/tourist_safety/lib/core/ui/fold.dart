import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';

/// For something that closes in place. Whoever read it to its end has its start above the screen: closing, it would
/// shrink away up there. The page goes back to its start while it closes, clear of the floating bar.
void foldIntoView(BuildContext item, {Duration duration = AppMotion.medium, Curve curve = AppMotion.enter}) {
  final list = Scrollable.maybeOf(item, axis: Axis.vertical);
  final view = list?.context.findRenderObject();
  final box = item.findRenderObject();
  if (list == null || view is! RenderBox || box is! RenderBox || !view.hasSize || !box.attached || !box.hasSize) return;
  final clear = math.max(
    view.localToGlobal(Offset.zero).dy + AppSpacing.sm,
    MediaQuery.paddingOf(item).top + AppBars.topHeight + AppBars.gap * 2,
  );
  final by = clear - box.localToGlobal(Offset.zero).dy;
  if (by <= 0) return;
  final at = list.position;
  final to = (at.axisDirection == AxisDirection.up ? at.pixels + by : at.pixels - by)
      .clamp(at.minScrollExtent, at.maxScrollExtent)
      .toDouble();
  duration == Duration.zero ? at.jumpTo(to) : at.animateTo(to, duration: duration, curve: curve);
}
