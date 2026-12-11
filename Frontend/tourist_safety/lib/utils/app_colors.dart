// lib/utils/app_colors.dart (COMPLETE REPLACEMENT)
import 'package:material_ui/material_ui.dart';
import 'theme_manager.dart';

class AppColors {
  // ========== LIGHT THEME COLORS ==========
  static const Color lightPrimary = Color(0xFF2DD4BF);
  static const Color lightPrimaryDark = Color(0xFF0F766E);
  static const Color lightSecondary = Color(0xFF34D399);
  static const Color lightBackground = Color(0xFFF0F2F5); // Slightly darker for contrast
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightSurfaceVariant = Color(0xFFF8FAFC);
  static const Color lightTextPrimary = Color(0xFF1E293B);
  // 5.5:1 on the page colour (was 4.2:1). Hint 4.5:1 on white (was 2.6:1).
  static const Color lightTextSecondary = Color(0xFF566377);
  static const Color lightTextHint = Color(0xFF6B7788);
  static const Color lightBorder = Color(0xFFE2E8F0);
  static const Color lightDivider = Color(0xFFF1F5F9);

  // ========== DARK THEME COLORS ==========
  static const Color darkPrimary = Color(0xFF2DD4BF);
  static const Color darkPrimaryDark = Color(0xFF14B8A6);
  static const Color darkSecondary = Color(0xFF34D399);
  static const Color darkBackground = Color(0xFF0B1120); // Darker for better contrast
  static const Color darkSurface = Color(0xFF1A2332); // Elevated surface
  static const Color darkSurfaceVariant = Color(0xFF283142); // Slightly lighter variant
  static const Color darkTextPrimary = Color(0xFFF1F5F9);
  static const Color darkTextSecondary = Color(0xFFA1A9B8);
  static const Color darkTextHint = Color(0xFF6B7280);
  static const Color darkBorder = Color(0xFF374151);
  static const Color darkDivider = Color(0xFF2D3748);

  // ========== COMMON COLORS (same in both themes) ==========
  static const Color error = Color(0xFFEF4444);
  static const Color success = Color(0xFF10B981);
  static const Color warning = Color(0xFFF59E0B);
  static const Color info = Color(0xFF3B82F6);

  /// The blue of "read" ticks (spec §5.20), readable on the teal bubble in either theme.
  static Color readTickFor(Brightness b) => b == Brightness.dark ? const Color(0xFF53BDEB) : const Color(0xFF2563EB);

  // ========== OFFLINE / SCRIM ==========
  /// Muted surface used for the top bar (and chips) while the device is offline.
  static const Color lightOfflineTint = Color(0xFFE4E8EF);
  static const Color darkOfflineTint = Color(0xFF242B37);
  static const Color offlineAccent = Color(0xFF64748B);

  /// Base colour of the edge scrims behind floating bars (alpha from AppScrims).
  static const Color scrim = Color(0xFF000000);

  static Color offlineTintFor(Brightness b) => b == Brightness.dark ? darkOfflineTint : lightOfflineTint;

  // ========== DYNAMIC GETTERS (change based on theme) ==========
  /// Light theme: deep teal #0F766E (5.5:1 on white, so it works as text, icon AND button fill
  /// with white text). Brand teal #2DD4BF was 1.9:1 on white. Dark theme keeps the brand teal
  /// (10:1 on the dark page) and takes dark text via [onPrimary].
  static Color get primary => ThemeManager().isDarkMode ? darkPrimary : lightPrimaryDark;
  static Color get primaryDark => ThemeManager().isDarkMode ? darkPrimaryDark : lightPrimaryDark;

  /// Text/icons ON a [primary] fill: white on the deep teal, dark teal on the bright teal (7.8:1).
  static Color get onPrimary => ThemeManager().isDarkMode ? const Color(0xFF042F2E) : Colors.white;

  /// Status colours as TEXT or small icons on a light page. The base colours (#EF4444, #F59E0B,
  /// #10B981) are 3.8 / 2.1 / 2.5 : 1 on white. These are 6.5 / 5.0 / 5.5 : 1. On dark they are
  /// the base colours (>= 5:1 there).
  static Color get errorText => ThemeManager().isDarkMode ? error : const Color(0xFFB91C1C);
  static Color get warningText => ThemeManager().isDarkMode ? warning : const Color(0xFFB45309);
  static Color get successText => ThemeManager().isDarkMode ? success : const Color(0xFF047857);

  /// The offline chip's text/icon (5.3:1 on the chip over the light bar tint, 8.3:1 on dark).
  static Color get offlineInk => ThemeManager().isDarkMode ? const Color(0xFFCBD5E1) : const Color(0xFF475569);
  static Color get secondary => ThemeManager().isDarkMode ? darkSecondary : lightSecondary;
  static Color get background => ThemeManager().isDarkMode ? darkBackground : lightBackground;
  static Color get surface => ThemeManager().isDarkMode ? darkSurface : lightSurface;
  static Color get surfaceVariant => ThemeManager().isDarkMode ? darkSurfaceVariant : lightSurfaceVariant;
  static Color get textPrimary => ThemeManager().isDarkMode ? darkTextPrimary : lightTextPrimary;
  static Color get textSecondary => ThemeManager().isDarkMode ? darkTextSecondary : lightTextSecondary;
  static Color get textHint => ThemeManager().isDarkMode ? darkTextHint : lightTextHint;
  static Color get border => ThemeManager().isDarkMode ? darkBorder : lightBorder;
  static Color get divider => ThemeManager().isDarkMode ? darkDivider : lightDivider;
  static Color get offlineTint => ThemeManager().isDarkMode ? darkOfflineTint : lightOfflineTint;
  
  // Special getter for disabled state
  static Color get disabled => border.withValues(alpha: 0.5);

  // Card background (slightly elevated from surface)
  static Color get cardBackground => ThemeManager().isDarkMode
      ? darkSurfaceVariant
      : lightSurface;

  // Input background
  static Color get inputBackground => ThemeManager().isDarkMode
      ? darkSurfaceVariant
      : lightSurfaceVariant;

  // Scaffold background (usually same as background)
  static Color get scaffoldBackground => background;


static Color get cardSurface => ThemeManager().isDarkMode 
      ? const Color(0xFF1E293B) // Slightly lighter than dark background
      : Colors.white;

  // For the AI Analysis cards to look good in both modes
  static Color get aiCardBackground => ThemeManager().isDarkMode
      ? const Color(0xFF2D1B4E) // Deep purple for dark mode
      : Colors.purple.shade50;

  static Color get aiCardBorder => ThemeManager().isDarkMode
      ? Colors.purple.withValues(alpha: 0.3)
      : Colors.purple.shade100;
      
  // Glassmorphism effect base
  static Color get glassSurface => ThemeManager().isDarkMode
      ? Colors.black.withValues(alpha: 0.6)
      : Colors.white.withValues(alpha: 0.7);

  // ========== GRADIENTS ==========
  static LinearGradient get primaryGradient => LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [primary, secondary],
  );

  static LinearGradient get surfaceGradient => LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: ThemeManager().isDarkMode
        ? [darkSurface, darkBackground]
        : [lightSurface, lightBackground],
  );

  // ========== STATUS COLORS WITH VARIANTS ==========
  static Color get errorLight => ThemeManager().isDarkMode 
      ? error.withValues(alpha: 0.2)
      : const Color(0xFFFEE2E2);
  
  static Color get successLight => ThemeManager().isDarkMode
      ? success.withValues(alpha: 0.2)
      : const Color(0xFFD1FAE5);

  static Color get warningLight => ThemeManager().isDarkMode
      ? warning.withValues(alpha: 0.2)
      : const Color(0xFFFEF3C7);

  static Color get infoLight => ThemeManager().isDarkMode
      ? info.withValues(alpha: 0.2)
      : const Color(0xFFDBEAFE);

  // ========== SHADOW COLORS ==========
  static Color get shadowLight => Colors.black.withValues(alpha: 0.05);
  
  static Color get shadowMedium => Colors.black.withValues(alpha: 0.1);
  static Color get shadowDark => Colors.black.withValues(alpha: 0.15);

  // ========== OVERLAY COLORS ==========
  static Color get overlay => Colors.black.withValues(alpha: 0.5);
  static Color get overlayLight => Colors.black.withValues(alpha: 0.3);

  // ========== SHIMMER COLORS FOR LOADING ==========
  static Color get shimmerBase => ThemeManager().isDarkMode
      ? darkSurface
      : Colors.grey.shade300;
  
  static Color get shimmerHighlight => ThemeManager().isDarkMode
      ? darkSurfaceVariant
      : Colors.grey.shade100;





      // ========== SEMANTIC SURFACES & CONTENT (THE FIX) ==========
  // These adapt based on theme:
  // Light Mode: Light pastel background, Dark strong text.
  // Dark Mode:  Dark transparent background, Light pastel text.

  // 1. Success / Green
  static Color get successSurface => ThemeManager().isDarkMode ? success.withValues(alpha: 0.15) : Colors.green.shade50;
  static Color get successContent => ThemeManager().isDarkMode ? Colors.green.shade200 : Colors.green.shade700;
  static Color get successBorder  => ThemeManager().isDarkMode ? success.withValues(alpha: 0.3) : Colors.green.shade200;

  // 2. Info / Blue
  static Color get infoSurface => ThemeManager().isDarkMode ? info.withValues(alpha: 0.15) : Colors.blue.shade50;
  static Color get infoContent => ThemeManager().isDarkMode ? Colors.blue.shade200 : Colors.blue.shade700;
  static Color get infoBorder  => ThemeManager().isDarkMode ? info.withValues(alpha: 0.3) : Colors.blue.shade200;

  // 3. Warning / Amber / Orange
  static Color get warningSurface => ThemeManager().isDarkMode ? warning.withValues(alpha: 0.15) : Colors.amber.shade50;
  static Color get warningContent => ThemeManager().isDarkMode ? Colors.amber.shade200 : Colors.amber.shade800;
  static Color get warningBorder  => ThemeManager().isDarkMode ? warning.withValues(alpha: 0.3) : Colors.amber.shade200;

  // 4. Error / Red
  static Color get errorSurface => ThemeManager().isDarkMode ? error.withValues(alpha: 0.15) : Colors.red.shade50;
  static Color get errorContent => ThemeManager().isDarkMode ? Colors.red.shade200 : Colors.red.shade900;
  static Color get errorBorder  => ThemeManager().isDarkMode ? error.withValues(alpha: 0.3) : Colors.red.shade200;

  // 5. Purple
  static Color get purpleSurface => ThemeManager().isDarkMode ? Colors.purple.withValues(alpha: 0.15) : Colors.purple.shade50;
  static Color get purpleContent => ThemeManager().isDarkMode ? Colors.purple.shade200 : Colors.purple.shade700;
  static Color get purpleBorder  => ThemeManager().isDarkMode ? Colors.purple.withValues(alpha: 0.3) : Colors.purple.shade200;

  // 6. Teal
  static Color get tealSurface => ThemeManager().isDarkMode ? Colors.teal.withValues(alpha: 0.15) : Colors.teal.shade50;
  static Color get tealContent => ThemeManager().isDarkMode ? Colors.teal.shade200 : Colors.teal.shade700;
  
  // 7. Indigo
  static Color get indigoSurface => ThemeManager().isDarkMode ? Colors.indigo.withValues(alpha: 0.15) : Colors.indigo.shade50;
  static Color get indigoContent => ThemeManager().isDarkMode ? Colors.indigo.shade200 : Colors.indigo.shade700;
}


