import 'package:material_ui/material_ui.dart';

import '../theme/tokens.dart';

/// Height of the top scrim: the status bar plus 72 dp.
double topScrimExtent(EdgeInsets padding) => padding.top + 72;

/// Height of the bottom scrim: the bar, 24 dp above it, and the system navigation inset.
double bottomScrimExtent(EdgeInsets padding) => AppBars.bottomSpace(padding) + 24 - AppBars.bottomRise;

/// Hides content scrolling under the status bar (filled with the page background) and fades it
/// out under the floating top bar.
/// A floating bar [gap] below the status bar, with its shadow: nothing is drawn over the status
/// bar, and the shadow fades in across the gap, so the strip above keeps the page's colour and
/// shows no hard edge. Lay the child out from the status bar's edge down.
class BelowStatusBar extends StatelessWidget {
  const BelowStatusBar({super.key, required this.gap, required this.child});

  final double gap;
  final Widget child;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: ClipRect(
      child: ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (rect) => LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: const [Color(0x00FFFFFF), Color(0xFFFFFFFF)],
          stops: [
            0,
            rect.height <= 0 ? 1 : (gap / rect.height).clamp(0.0, 1.0),
          ],
        ).createShader(rect),
        child: child,
      ),
    ),
  );
}

class TopScrim extends StatelessWidget {
  const TopScrim({super.key});

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    final extent = topScrimExtent(padding);
    final page = Theme.of(context).scaffoldBackgroundColor;
    return IgnorePointer(
      child: SizedBox(
        height: extent,
        width: double.infinity,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                page,
                page,
                page.withValues(alpha: 0.85),
                page.withValues(alpha: 0),
              ],
              stops: [0, padding.top / extent, (padding.top + 28) / extent, 1],
            ),
          ),
        ),
      ),
    );
  }
}

/// Content fades out under the floating bottom bar and the gesture area: into the page's own colour, so a light page shows
/// no dark band. Over the map, and in the dark theme, it is a shade.
class BottomScrim extends StatelessWidget {
  const BottomScrim({super.key, this.overMap = false});

  final bool overMap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fades = theme.brightness == Brightness.light && !overMap;
    final color = fades ? theme.scaffoldBackgroundColor : Colors.black;
    final alpha = fades ? 0.94 : AppScrims.bottomAlpha(theme.brightness);
    return IgnorePointer(
      child: SizedBox(
        height: bottomScrimExtent(MediaQuery.paddingOf(context)),
        width: double.infinity,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [color.withValues(alpha: alpha), color.withValues(alpha: 0)],
            ),
          ),
        ),
      ),
    );
  }
}
