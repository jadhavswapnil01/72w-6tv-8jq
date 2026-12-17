import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../utils/theme_manager.dart';

/// System, light or dark: lives on the profile page.
class ThemeChoice extends StatelessWidget {
  const ThemeChoice({super.key});

  @override
  Widget build(BuildContext context) {
    final themes = ThemeManager();
    return ListenableBuilder(
      listenable: themes,
      builder: (context, _) {
        // Icons only where there is room; the label always shrinks instead of wrapping.
        final room =
            MediaQuery.sizeOf(context).width >= 360 &&
            MediaQuery.textScalerOf(context).scale(14) <= 17;
        Widget label(String t) =>
            FittedBox(fit: BoxFit.scaleDown, child: Text(t, maxLines: 1));
        return Padding(
          padding: const EdgeInsets.all(12),
          child: SizedBox(
            width: double.infinity,
            child: SegmentedButton<AppThemeMode>(
              segments: [
                ButtonSegment(
                  value: AppThemeMode.system,
                  label: label('System'),
                  icon: room ? const Icon(Iconsax.mobile, size: 18) : null,
                ),
                ButtonSegment(
                  value: AppThemeMode.light,
                  label: label('Light'),
                  icon: room ? const Icon(Iconsax.sun_1, size: 18) : null,
                ),
                ButtonSegment(
                  value: AppThemeMode.dark,
                  label: label('Dark'),
                  icon: room ? const Icon(Iconsax.moon, size: 18) : null,
                ),
              ],
              selected: {themes.themeMode},
              showSelectedIcon: false,
              onSelectionChanged: (s) {
                HapticFeedback.selectionClick();
                themes.setThemeMode(s.first);
              },
            ),
          ),
        );
      },
    );
  }
}
