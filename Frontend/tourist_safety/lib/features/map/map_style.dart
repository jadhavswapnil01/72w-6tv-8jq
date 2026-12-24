import 'package:flutter/services.dart';

import '../../utils/theme_manager.dart';

final _styles = <bool, Future<String?>>{};

/// How our maps look, in the theme of the moment. Null when it cannot be read: then Google's own look.
Future<String?> mapStyle() {
  final dark = ThemeManager().isDarkMode;
  return _styles[dark] ??= rootBundle
      .loadString(dark ? 'assets/map_style_dark.json' : 'assets/map_style.json')
      .then<String?>((s) => s, onError: (_) => null);
}
