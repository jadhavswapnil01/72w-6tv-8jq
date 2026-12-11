// DROP-IN REPLACEMENT  ->  lib/utils/theme_manager.dart
//
// What changed
//  * Observes the PHONE's brightness. In "System" mode a system light/dark switch now notifies
//    listeners (before, only Material widgets followed it, AppColors users stayed stale).
//  * `brightness` getter added. Public API is otherwise identical.
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum AppThemeMode { light, dark, system }

class ThemeManager extends ChangeNotifier with WidgetsBindingObserver {
  static final ThemeManager _instance = ThemeManager._internal();
  factory ThemeManager() => _instance;
  ThemeManager._internal();

  AppThemeMode _themeMode = AppThemeMode.system; // Default to system
  AppThemeMode get themeMode => _themeMode;

  bool _observing = false;
  Brightness _lastPlatform = Brightness.light;

  Brightness get _platform => SchedulerBinding.instance.platformDispatcher.platformBrightness;

  ThemeMode get materialThemeMode => switch (_themeMode) {
        AppThemeMode.light => ThemeMode.light,
        AppThemeMode.dark => ThemeMode.dark,
        AppThemeMode.system => ThemeMode.system,
      };

  bool get isDarkMode => switch (_themeMode) {
        AppThemeMode.light => false,
        AppThemeMode.dark => true,
        AppThemeMode.system => _platform == Brightness.dark,
      };

  Brightness get brightness => isDarkMode ? Brightness.dark : Brightness.light;

  void _observe() {
    if (_observing) return;
    _observing = true;
    _lastPlatform = _platform;
    WidgetsBinding.instance.addObserver(this);
  }

  /// The phone switched between light and dark. Only matters in System mode.
  @override
  void didChangePlatformBrightness() {
    final now = _platform;
    if (now == _lastPlatform) return;
    _lastPlatform = now;
    if (_themeMode == AppThemeMode.system) notifyListeners();
  }

  Future<void> initialize() async {
    _observe(); // before anything can fail, so a system switch is never missed
    final prefs = await SharedPreferences.getInstance();
    final savedMode = prefs.getString('theme_mode') ?? 'system';

    _themeMode = AppThemeMode.values.firstWhere(
      (e) => e.name == savedMode,
      orElse: () => AppThemeMode.system,
    );

    debugPrint('Theme initialized: $_themeMode (isDark: $isDarkMode)');
    notifyListeners();
  }

  Future<void> setThemeMode(AppThemeMode mode) async {
    if (_themeMode == mode) return;

    _themeMode = mode;
    notifyListeners(); // switch at once; saving can follow
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('theme_mode', mode.name);
    debugPrint('Theme changed to: $mode (isDark: $isDarkMode)');
  }

  // Convenience methods
  Future<void> setLightMode() => setThemeMode(AppThemeMode.light);
  Future<void> setDarkMode() => setThemeMode(AppThemeMode.dark);
  Future<void> setSystemMode() => setThemeMode(AppThemeMode.system);

  /// Toggle between light and dark (ignoring system).
  Future<void> toggleTheme() => setThemeMode(isDarkMode ? AppThemeMode.light : AppThemeMode.dark);

  String get themeModeLabel => switch (_themeMode) {
        AppThemeMode.light => 'Light',
        AppThemeMode.dark => 'Dark',
        AppThemeMode.system => 'System',
      };
}
