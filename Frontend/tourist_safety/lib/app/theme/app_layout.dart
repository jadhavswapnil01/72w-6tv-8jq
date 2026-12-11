// NEW FILE  ->  lib/app/theme/app_layout.dart
//
// Layout and accessibility constants used by the overflow work (R11). One place to tune them.
import 'package:flutter/widgets.dart';

abstract final class AppLayout {
  /// Smallest tappable size (Material / WCAG 2.2 target size guidance).
  static const double minTapTarget = 48;

  /// Android 16 ignores portrait locks on windows >= 600 dp wide (apps targeting API 36), and
  /// API 37 removes the opt-out. Above this width the whole app is centred in a column this wide.
  static const double maxContentWidth = 640;

  /// Global text scale window. 1.4 keeps most of the accessibility range (Android's largest
  /// font setting is about 2.0) while the layouts are verified against it by the overflow test.
  static const double minTextScale = 0.9;
  static const double maxTextScale = 1.4;

  /// Bars with fixed heights (bottom bar, SOS banner) scale less so they never outgrow their box.
  static const double barMaxTextScale = 1.15;

  /// Below this width (dp) screens use their compact layouts.
  static const double compactWidth = 340;

  static bool isCompact(BuildContext context) =>
      MediaQuery.sizeOf(context).width < compactWidth;

  /// A duration that collapses to zero when the user turned animations off.
  static Duration motion(BuildContext context, Duration base) =>
      MediaQuery.disableAnimationsOf(context) ? Duration.zero : base;

  /// Wrap fixed-height chrome so large fonts cannot overflow it.
  static Widget clampBar(Widget child, {double max = barMaxTextScale}) =>
      MediaQuery.withClampedTextScaling(maxScaleFactor: max, child: child);
}
