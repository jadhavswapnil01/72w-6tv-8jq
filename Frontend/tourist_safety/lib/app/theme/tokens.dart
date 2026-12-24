import 'dart:ui' show Brightness;

import 'package:flutter/animation.dart';
import 'package:flutter/painting.dart';

/// Spacing scale (4 dp rhythm).
abstract final class AppSpacing {
  static const double xxs = 2;
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;
  static const double xxxl = 48;
}

/// Corner radii.
abstract final class AppRadii {
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 22;
  static const double sheet = 24;
  static const double pill = 999;

  static const BorderRadius smAll = BorderRadius.all(Radius.circular(sm));
  static const BorderRadius mdAll = BorderRadius.all(Radius.circular(md));
  static const BorderRadius lgAll = BorderRadius.all(Radius.circular(lg));
  static const BorderRadius xlAll = BorderRadius.all(Radius.circular(xl));
  static const BorderRadius pillAll = BorderRadius.all(Radius.circular(pill));
}

/// Motion tokens: short for state changes, medium for components, long for screens.
abstract final class AppMotion {
  static const Duration short = Duration(milliseconds: 150);
  static const Duration medium = Duration(milliseconds: 250);
  static const Duration long = Duration(milliseconds: 400);
  static const Curve enter = Curves.easeOutCubic;
  static const Curve exit = Curves.easeInCubic;
  static const Curve standard = Curves.easeInOutCubic;
}

/// Geometry shared by the floating top bar and bottom bar. Both stand in the way of what they float over: they stay low.
abstract final class AppBars {
  static const double horizontalMargin = 12;
  static const double radius = 22;
  static const double topHeight = 56;
  static const double bottomHeight = 54;

  /// How far the bottom bar rises in its middle, around the SOS button.
  static const double bottomRise = 8;
  static const double gap = 8;

  /// Between the bottom bar and the system's own.
  static const double bottomGap = 6;

  /// What the bottom bar takes from the foot of the screen, the system's bar included.
  static double bottomSpace(EdgeInsets padding) => padding.bottom + bottomGap + bottomHeight + bottomRise;

  /// Room kept below a top bar for its edge shadow.
  static const double shadowRoom = 8;

  /// The top bar's elevation shadow, cast by its rounded shape itself so it hugs the bar instead
  /// of spreading out to the sides (spec §5.17). Dark theme needs a deeper, darker one to read.
  static double topElevation(Brightness b) => b == Brightness.dark ? 6 : 3;
  static Color topShadowColor(Brightness b) => const Color(
    0xFF000000,
  ).withValues(alpha: b == Brightness.dark ? 0.9 : 0.45);

  /// The bottom bar's: the mirror, a thin edge on the content above, the glow below and sideways.
  static List<BoxShadow> bottomShadow(Brightness b) => _shadow(b, towards: 1);

  /// [towards] is the side the glow goes (1: down). The glow's box is drawn 4 in from the bar and
  /// 18 towards that side, so on the other side it ends about 4 past the bar's edge.
  static List<BoxShadow> _shadow(Brightness b, {required double towards}) {
    final dark = b == Brightness.dark;
    return [
      BoxShadow(
        color: const Color(0xFF000000).withValues(alpha: dark ? 0.40 : 0.08),
        blurRadius: 2,
        offset: Offset(0, -towards),
      ),
      BoxShadow(
        color: const Color(0xFF000000).withValues(alpha: dark ? 0.55 : 0.26),
        blurRadius: 22,
        spreadRadius: -4,
        offset: Offset(0, 18 * towards),
      ),
    ];
  }
}

/// Edge scrims behind the floating bars (black, alpha fades to 0 towards the content).
abstract final class AppScrims {
  static const double _bottomMax = 0.85;
  static const double _topMax = 0.6;
  static const double _lightFactor = 0.4;

  static double bottomAlpha(Brightness b) =>
      b == Brightness.dark ? _bottomMax : _bottomMax * _lightFactor;
  static double topAlpha(Brightness b) =>
      b == Brightness.dark ? _topMax : _topMax * _lightFactor;
}
