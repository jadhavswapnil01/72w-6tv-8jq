import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoPageTransitionsBuilder;
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../utils/app_colors.dart';
import 'tokens.dart';

const String kAppFontFamily = 'Inter';

/// Saarthi theme for [brightness]. Colours come from [AppColors]; type is bundled Inter.
ThemeData buildTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  // Deep teal on light (5.5:1 on white), brand teal on dark. See AppColors.primary.
  final primary = dark ? AppColors.darkPrimary : AppColors.lightPrimaryDark;
  final background = dark
      ? AppColors.darkBackground
      : AppColors.lightBackground;
  final surface = dark ? AppColors.darkSurface : AppColors.lightSurface;
  final surfaceVariant = dark
      ? AppColors.darkSurfaceVariant
      : AppColors.lightSurfaceVariant;
  final textPrimary = dark
      ? AppColors.darkTextPrimary
      : AppColors.lightTextPrimary;
  final textSecondary = dark
      ? AppColors.darkTextSecondary
      : AppColors.lightTextSecondary;
  final textHint = dark ? AppColors.darkTextHint : AppColors.lightTextHint;
  final border = dark ? AppColors.darkBorder : AppColors.lightBorder;
  final divider = dark ? AppColors.darkDivider : AppColors.lightDivider;

  final scheme =
      ColorScheme.fromSeed(seedColor: primary, brightness: brightness).copyWith(
        primary: primary,
        onPrimary: dark ? const Color(0xFF042F2E) : Colors.white,
        primaryContainer: dark
            ? const Color(0xFF134E4A)
            : const Color(0xFFCCFBF1),
        onPrimaryContainer: dark
            ? const Color(0xFFCCFBF1)
            : const Color(0xFF134E4A),
        // scheme.secondary is used as text ("Online") and as a dot: #34D399 is 1.9:1 on white,
        // emerald-700 is 5.5:1.
        secondary: dark ? AppColors.darkSecondary : const Color(0xFF047857),
        onSecondary: dark ? const Color(0xFF052E16) : Colors.white,
        surface: surface,
        onSurface: textPrimary,
        onSurfaceVariant: textSecondary,
        surfaceContainerLowest: background,
        surfaceContainerLow: dark
            ? const Color(0xFF131B2A)
            : const Color(0xFFF7F8FA),
        surfaceContainer: surfaceVariant,
        surfaceContainerHigh: dark
            ? const Color(0xFF2E384A)
            : const Color(0xFFEEF1F5),
        surfaceContainerHighest: dark
            ? const Color(0xFF364154)
            : const Color(0xFFE6EAF0),
        outline: border,
        outlineVariant: divider,
        error: AppColors.error,
        onError: Colors.white,
        scrim: AppColors.scrim,
      );

  final base = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    fontFamily: kAppFontFamily,
  );
  final text = base.textTheme.apply(
    bodyColor: textPrimary,
    displayColor: textPrimary,
  );

  const buttonShape = RoundedRectangleBorder(borderRadius: AppRadii.mdAll);
  const buttonPadding = EdgeInsets.symmetric(
    horizontal: AppSpacing.xl,
    vertical: AppSpacing.md,
  );
  final buttonText = text.labelLarge!.copyWith(
    fontWeight: FontWeight.w600,
    letterSpacing: 0.1,
  );

  OutlineInputBorder inputBorder(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: AppRadii.mdAll,
        borderSide: BorderSide(color: color, width: width),
      );

  return base.copyWith(
    scaffoldBackgroundColor: background,
    canvasColor: background,
    primaryColor: primary,
    dividerColor: divider,
    textTheme: text,
    splashFactory: InkSparkle.splashFactory,
    // Android: the platform's own push transition, and the predictive-back preview on a back
    // swipe (Android 14+; needs android:enableOnBackInvokedCallback, see the manifest).
    pageTransitionsTheme: PageTransitionsTheme(
      builders: {
        TargetPlatform.android: const PredictiveBackPageTransitionsBuilder(),
        TargetPlatform.iOS: const CupertinoPageTransitionsBuilder(),
        if (!kIsWeb)
          TargetPlatform.windows: const FadeForwardsPageTransitionsBuilder(),
      },
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: background,
      foregroundColor: textPrimary,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: text.titleLarge!.copyWith(
        fontWeight: FontWeight.w600,
        fontSize: 20,
      ),
      iconTheme: IconThemeData(color: textPrimary),
      systemOverlayStyle: overlayStyleFor(brightness),
    ),
    // Material draws an off switch's thumb and outline in `outline`, which this theme keeps as a faint
    // border colour: off switches all but vanished in both themes. Off is slate here (5:1 on the light
    // card, 6:1 on the dark one), on is the brand colour.
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) {
        final on = s.contains(WidgetState.selected);
        if (s.contains(WidgetState.disabled)) {
          return on ? surface : textPrimary.withValues(alpha: 0.38);
        }
        return on
            ? scheme.onPrimary
            : (dark ? const Color(0xFF94A3B8) : const Color(0xFF64748B));
      }),
      trackColor: WidgetStateProperty.resolveWith((s) {
        final on = s.contains(WidgetState.selected);
        if (s.contains(WidgetState.disabled)) {
          return textPrimary.withValues(alpha: on ? 0.12 : 0.05);
        }
        return on
            ? primary
            : (dark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0));
      }),
      trackOutlineColor: WidgetStateProperty.resolveWith((s) {
        if (s.contains(WidgetState.selected)) return Colors.transparent;
        if (s.contains(WidgetState.disabled))
          return textPrimary.withValues(alpha: 0.12);
        return dark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
      }),
      trackOutlineWidth: const WidgetStatePropertyAll(2),
    ),
    cardTheme: CardThemeData(
      color: surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.lgAll,
        side: BorderSide(color: border),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: buttonShape,
        padding: buttonPadding,
        minimumSize: const Size(64, 48),
        textStyle: buttonText,
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        shape: buttonShape,
        padding: buttonPadding,
        minimumSize: const Size(64, 48),
        textStyle: buttonText,
        elevation: 0,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: buttonShape,
        padding: buttonPadding,
        minimumSize: const Size(64, 48),
        textStyle: buttonText,
        side: BorderSide(color: border),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(shape: buttonShape, textStyle: buttonText),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark
          ? AppColors.darkSurfaceVariant
          : AppColors.lightSurfaceVariant,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: 14,
      ),
      hintStyle: text.bodyMedium!.copyWith(color: textHint),
      labelStyle: text.bodyMedium!.copyWith(color: textSecondary),
      border: inputBorder(border),
      enabledBorder: inputBorder(border),
      focusedBorder: inputBorder(primary, 1.6),
      errorBorder: inputBorder(AppColors.error),
      focusedErrorBorder: inputBorder(AppColors.error, 1.6),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: surface,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: border,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppRadii.sheet),
        ),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: surface,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(20)),
      ),
      titleTextStyle: text.titleLarge!.copyWith(fontWeight: FontWeight.w600),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: dark
          ? AppColors.darkSurfaceVariant
          : AppColors.lightTextPrimary,
      contentTextStyle: text.bodyMedium!.copyWith(
        color: dark ? textPrimary : Colors.white,
      ),
      // The bar is dark in both looks: "Undo" in the light teal can be read on it.
      actionTextColor: AppColors.darkPrimary,
      shape: const RoundedRectangleBorder(borderRadius: AppRadii.mdAll),
      // Above the bottom bar: a message never lies over SOS and the tabs.
      insetPadding: const EdgeInsets.fromLTRB(
        AppBars.horizontalMargin,
        0,
        AppBars.horizontalMargin,
        AppBars.bottomGap + AppBars.bottomHeight + AppBars.bottomRise + AppBars.gap,
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      shape: const StadiumBorder(),
      side: BorderSide(color: border),
      labelStyle: text.labelLarge!.copyWith(fontWeight: FontWeight.w500),
    ),
    dividerTheme: DividerThemeData(color: divider, thickness: 1, space: 1),
    listTileTheme: ListTileThemeData(
      iconColor: textSecondary,
      shape: const RoundedRectangleBorder(borderRadius: AppRadii.mdAll),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: primary,
      linearTrackColor: divider,
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: primary,
      selectionColor: primary.withValues(alpha: 0.3),
      selectionHandleColor: primary,
    ),
    // One date picker for the whole app. Delete every `builder: ... ThemeData.light()` override
    // around showDateRangePicker (itenarary.dart, enhanced_map_view_screen.dart x2).
    datePickerTheme: DatePickerThemeData(
      backgroundColor: surface,
      surfaceTintColor: Colors.transparent,
      headerBackgroundColor: scheme.primaryContainer,
      headerForegroundColor: scheme.onPrimaryContainer,
      rangeSelectionBackgroundColor: primary.withValues(alpha: 0.16),
      rangeSelectionOverlayColor: WidgetStatePropertyAll(
        primary.withValues(alpha: 0.08),
      ),
      todayBorder: BorderSide(color: primary),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(AppRadii.sheet)),
      ),
    ),
    // Map buttons etc. follow the theme (they were Colors.white in dark mode).
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: scheme.surfaceContainerHigh,
      foregroundColor: primary,
      elevation: 3,
      highlightElevation: 4,
      shape: const RoundedRectangleBorder(borderRadius: AppRadii.mdAll),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: scheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(borderRadius: AppRadii.mdAll),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: primary,
      unselectedLabelColor: textSecondary,
      indicatorColor: primary,
      dividerColor: divider,
      labelStyle: text.titleSmall?.copyWith(fontWeight: FontWeight.w700),
      unselectedLabelStyle: text.titleSmall,
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        visualDensity: VisualDensity.compact,
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: AppSpacing.sm),
        ),
        shape: const WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: AppRadii.mdAll),
        ),
      ),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: dark ? AppColors.darkSurfaceVariant : AppColors.lightTextPrimary,
        borderRadius: AppRadii.smAll,
      ),
      textStyle: text.bodySmall!.copyWith(
        color: dark ? textPrimary : Colors.white,
      ),
    ),
  );
}

/// System bars for the theme: a clear status bar over the page, and a navigation bar in the page
/// colour with buttons that contrast with it. Android 14 and below paint the navigation bar in
/// that colour (the app does not draw behind it there; transparent showed the dark window with
/// dark buttons on it); Android 15+ ignores the colour and draws the page behind it, which looks
/// the same.
SystemUiOverlayStyle overlayStyleFor(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  return SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
    statusBarBrightness: brightness,
    systemNavigationBarColor: dark
        ? AppColors.darkBackground
        : AppColors.lightBackground,
    systemNavigationBarDividerColor: Colors.transparent,
    systemNavigationBarIconBrightness: dark
        ? Brightness.light
        : Brightness.dark,
    systemNavigationBarContrastEnforced: false,
  );
}

/// Registers the bundled font's licence so it appears on the licences page.
void registerFontLicenses() {
  LicenseRegistry.addLicense(() async* {
    final license = await rootBundle.loadString('assets/fonts/Inter-OFL.txt');
    yield LicenseEntryWithLineBreaks(const ['Inter'], license);
    // The letters of the pictures that are made of a trip.
    for (final (name, file) in const [('Caveat', 'Caveat'), ('Bebas Neue', 'BebasNeue'), ('DM Serif Display', 'DMSerifDisplay'), ('Space Mono', 'SpaceMono')]) {
      yield LicenseEntryWithLineBreaks([name], await rootBundle.loadString('assets/fonts/$file-OFL.txt'));
    }
  });
}
