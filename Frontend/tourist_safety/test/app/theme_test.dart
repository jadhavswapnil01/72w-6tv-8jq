import 'dart:convert';

import 'package:animations/animations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skeletonizer/skeletonizer.dart';
import 'package:tourist_safety/app/theme/app_chrome.dart';
import 'package:tourist_safety/app/theme/app_theme.dart';
import 'package:tourist_safety/app/theme/tokens.dart';
import 'package:tourist_safety/utils/app_colors.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('motion tokens follow the design (150 / 250 / 400 ms, cubic enter/exit)', () {
    expect(AppMotion.short, const Duration(milliseconds: 150));
    expect(AppMotion.medium, const Duration(milliseconds: 250));
    expect(AppMotion.long, const Duration(milliseconds: 400));
    expect(AppMotion.enter, Curves.easeOutCubic);
    expect(AppMotion.exit, Curves.easeInCubic);
  });

  test('floating bar geometry follows the design', () {
    expect(AppBars.horizontalMargin, 12);
    expect(AppBars.radius, 22);
    expect(AppBars.topHeight, 56);
    expect(AppBars.bottomHeight, 68);
  });

  group('bar shadows', () {
    /// How far past the bar's edge a shadow list still shows (2 sigma of the blur), per side.
    double reach(List<BoxShadow> shadows, {required double Function(Offset) along}) => shadows
        .map((s) => 2 * Shadow.convertRadiusToSigma(s.blurRadius) + s.spreadRadius + along(s.offset))
        .reduce((a, b) => a > b ? a : b);
    double below(List<BoxShadow> s) => reach(s, along: (o) => o.dy);
    double above(List<BoxShadow> s) => reach(s, along: (o) => -o.dy);
    double sideways(List<BoxShadow> s) => reach(s, along: (o) => o.dx.abs());

    for (final b in Brightness.values) {
      test('the top bar casts a shape-hugging elevation shadow, not a sideways glow ($b)', () {
        expect(AppBars.topElevation(b), inInclusiveRange(2, 8));
        expect(AppBars.topShadowColor(b).a, greaterThanOrEqualTo(0.4), reason: 'the bar stands out');
      });

      test('the bottom bar: the mirror, wide below and to the sides, hardly any above ($b)', () {
        final s = AppBars.bottomShadow(b);
        expect(above(s), lessThanOrEqualTo(6), reason: 'content above the bar stays clear');
        expect(below(s), greaterThanOrEqualTo(24));
        expect(sideways(s), greaterThanOrEqualTo(16));
      });
    }

    test('deeper in the dark theme, where a shadow needs more to show', () {
      double strongest(List<BoxShadow> s) => s.map((x) => x.color.a).reduce((a, b) => a > b ? a : b);
      expect(AppBars.topElevation(Brightness.dark), greaterThan(AppBars.topElevation(Brightness.light)));
      expect(AppBars.topShadowColor(Brightness.dark).a, greaterThan(AppBars.topShadowColor(Brightness.light).a));
      expect(strongest(AppBars.bottomShadow(Brightness.dark)), greaterThan(strongest(AppBars.bottomShadow(Brightness.light))));
    });
  });

  test('scrims are full strength in dark theme and 40 % in light theme', () {
    expect(AppScrims.bottomAlpha(Brightness.dark), 0.85);
    expect(AppScrims.topAlpha(Brightness.dark), 0.6);
    expect(AppScrims.bottomAlpha(Brightness.light), closeTo(0.34, 1e-9));
    expect(AppScrims.topAlpha(Brightness.light), closeTo(0.24, 1e-9));
  });

  for (final brightness in Brightness.values) {
    test('buildTheme($brightness) uses Inter, the AppColors palette and shared-axis pages', () {
      final dark = brightness == Brightness.dark;
      final theme = buildTheme(brightness);
      expect(theme.brightness, brightness);
      expect(theme.textTheme.bodyMedium!.fontFamily, 'Inter');
      expect(theme.textTheme.titleLarge!.fontFamily, 'Inter');
      expect(theme.colorScheme.primary, dark ? AppColors.darkPrimary : AppColors.lightPrimary);
      expect(theme.colorScheme.surface, dark ? AppColors.darkSurface : AppColors.lightSurface);
      expect(theme.scaffoldBackgroundColor, dark ? AppColors.darkBackground : AppColors.lightBackground);
      final builder = theme.pageTransitionsTheme.builders[TargetPlatform.android];
      expect(builder, isA<SharedAxisPageTransitionsBuilder>());
      expect((builder! as SharedAxisPageTransitionsBuilder).transitionType, SharedAxisTransitionType.horizontal);
    });
  }

  test('offline tint is a muted surface, distinct from the normal background, per brightness', () {
    expect(AppColors.offlineTintFor(Brightness.light), AppColors.lightOfflineTint);
    expect(AppColors.offlineTintFor(Brightness.dark), AppColors.darkOfflineTint);
    expect(AppColors.lightOfflineTint, isNot(AppColors.lightSurface));
    expect(AppColors.darkOfflineTint, isNot(AppColors.darkSurface));
    expect(AppColors.scrim, const Color(0xFF000000));
  });

  test('Inter regular, medium, semibold and bold are bundled', () async {
    final manifest = jsonDecode(await rootBundle.loadString('FontManifest.json')) as List<dynamic>;
    final inter = manifest.cast<Map<String, dynamic>>().firstWhere((f) => f['family'] == 'Inter');
    final weights = (inter['fonts'] as List<dynamic>).map((f) => (f as Map)['weight'] ?? 400).toSet();
    expect(weights, containsAll(<int>[400, 500, 600, 700]));
  });

  group('system bars', () {
    // What Android shows before the app sets anything: Flutter's 25% black status bar.
    const launchDefault = SystemUiOverlayStyle(statusBarColor: Color(0x40000000));

    Future<SystemUiOverlayStyle?> styleOn(WidgetTester t, Brightness brightness) async {
      SystemChrome.setSystemUIOverlayStyle(launchDefault);
      await t.pumpWidget(MaterialApp(
        theme: buildTheme(brightness),
        builder: appChrome,
        // No AppBar: the main tabs draw their own floating top bar.
        home: const Scaffold(body: Center(child: Text('Home'))),
      ));
      await t.pumpAndSettle(); // a switch of theme cross-fades first
      return SystemChrome.latestStyle;
    }

    testWidgets('a screen without an AppBar still gets a clear status bar from the first frame', (t) async {
      final light = await styleOn(t, Brightness.light);
      expect(light?.statusBarColor, Colors.transparent);
      expect(light?.statusBarIconBrightness, Brightness.dark, reason: 'dark icons on the light page');
      expect(light?.systemNavigationBarIconBrightness, Brightness.dark);
    });

    testWidgets('the navigation bar takes the page colour, so its buttons stay readable on every Android version', (t) async {
      // Android 14 and below paint the bar in this colour (transparent showed the dark window
      // behind it, with dark buttons on it); Android 15+ draws the page behind it instead.
      final light = await styleOn(t, Brightness.light);
      expect(light?.systemNavigationBarColor, AppColors.lightBackground);
      expect(light?.systemNavigationBarIconBrightness, Brightness.dark);
      final dark = await styleOn(t, Brightness.dark);
      expect(dark?.systemNavigationBarColor, AppColors.darkBackground);
      expect(dark?.systemNavigationBarIconBrightness, Brightness.light);
    });

    testWidgets('in dark mode the status bar stays clear and its icons turn light', (t) async {
      final dark = await styleOn(t, Brightness.dark);
      expect(dark?.statusBarColor, Colors.transparent);
      expect(dark?.statusBarIconBrightness, Brightness.light);
    });

    testWidgets('the app wrapper keeps the loading skeletons in the app theme', (t) async {
      await t.pumpWidget(MaterialApp(
        theme: buildTheme(Brightness.light),
        builder: appChrome,
        home: const Text('Loading'),
      ));
      expect(SkeletonizerConfig.maybeOf(t.element(find.text('Loading'))), isNotNull);
    });
  });
}
