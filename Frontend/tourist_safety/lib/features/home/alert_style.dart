import 'package:material_ui/material_ui.dart';
import 'package:iconsax/iconsax.dart';

import '../../utils/app_colors.dart';
import 'home_alerts.dart';

/// How an alert's seriousness reads and looks, the same wherever it shows.
extension AlertLevelStyle on AlertLevel {
  String get label => switch (this) {
        AlertLevel.high => 'High risk',
        AlertLevel.medium => 'Caution',
        AlertLevel.low => 'Advisory',
      };

  Color color(ColorScheme scheme) => switch (this) {
        AlertLevel.high => AppColors.error,
        AlertLevel.medium => AppColors.warning,
        AlertLevel.low => scheme.primary,
      };

  IconData get icon => switch (this) {
        AlertLevel.high => Iconsax.danger,
        AlertLevel.medium => Iconsax.warning_2,
        AlertLevel.low => Iconsax.info_circle,
      };
}

String placeName(String city) =>
    city.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).map((w) => w[0].toUpperCase() + w.substring(1)).join(' ');
