// DROP-IN REPLACEMENT  ->  lib/app/theme/app_chrome.dart
//
// What changed
//  * ThemeSync: when light/dark flips, every widget is rebuilt once. Screens that still read
//    AppColors getters (which do not depend on the Theme) now follow the switch, including a
//    system switch in "System" mode. This is the bridge until AppColors is retired.
//  * Global text-scale clamp (0.9 .. 1.4).
//  * Above 640 dp (tablets, foldables, desktop windows) the app is centred in a 640 dp column.
//  * Same system-bar styling and skeleton config as before.
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../../features/dev/radio_overlay.dart';
import '../../utils/theme_manager.dart';
import 'app_layout.dart';
import 'app_theme.dart';
import 'skeleton.dart';

/// Wraps every screen of the app (MaterialApp.builder).
///
/// The compatibility bridge gives packages still built on the SDK's Material (maps, markdown,
/// country picker, scanner, guided tours, QR, speech) the app's theme and Material localizations.
/// material_ui marks it deprecated by design, as a temporary migration utility; it goes once
/// those packages move to material_ui.
Widget appChrome(BuildContext context, Widget? child) =>
    // ignore: deprecated_member_use
    MaterialUiCompatibilityBridge(
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: overlayStyleFor(Theme.of(context).brightness),
        child: ThemeSync(
          child: MediaQuery.withClampedTextScaling(
            minScaleFactor: AppLayout.minTextScale,
            maxScaleFactor: AppLayout.maxTextScale,
            child: _MaxWidth(
              child: RadioOverlay(child: appSkeletons(context, child)),
            ),
          ),
        ),
      ),
    );

/// Rebuilds the whole tree once when the effective brightness changes.
///
/// Why not a key change? A key would throw away every State (navigation, forms, maps).
/// Marking elements dirty keeps state and costs one frame, on a rare event.
class ThemeSync extends StatefulWidget {
  const ThemeSync({super.key, required this.child});

  final Widget child;

  @override
  State<ThemeSync> createState() => _ThemeSyncState();
}

class _ThemeSyncState extends State<ThemeSync> {
  late bool _dark = ThemeManager().isDarkMode;

  @override
  void initState() {
    super.initState();
    ThemeManager().addListener(_changed);
  }

  @override
  void dispose() {
    ThemeManager().removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    final dark = ThemeManager().isDarkMode;
    if (dark == _dark) return;
    _dark = dark;
    // After this frame: marking elements dirty is not allowed while the framework is building.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      void mark(Element e) {
        e.markNeedsBuild();
        e.visitChildren(mark);
      }

      (context as Element).visitChildren(mark);
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Centres the app in a column on wide windows; the page behind it keeps the theme's colour.
class _MaxWidth extends StatelessWidget {
  const _MaxWidth({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    const max = AppLayout.maxContentWidth;
    if (media.size.width <= max) return child;
    return ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerLowest,
      child: Center(
        child: SizedBox(
          width: max,
          // Screens that read MediaQuery.size see the column, not the whole window.
          child: MediaQuery(
            data: media.copyWith(size: Size(max, media.size.height)),
            child: child,
          ),
        ),
      ),
    );
  }
}
