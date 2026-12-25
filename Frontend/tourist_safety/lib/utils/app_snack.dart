// lib/utils/app_snack.dart
//
// One snackbar helper instead of ~20 copy-pasted `_showSnackBar` methods.

import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/utils/app_colors.dart';

abstract final class AppSnack {
  static void show(
    BuildContext context,
    String message, {
    bool isError = false,
    SnackBarAction? action,
    Duration? duration,
  }) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? AppColors.error : AppColors.success,
        behavior: SnackBarBehavior.floating,
        duration: duration ?? Duration(seconds: isError ? 4 : 2),
        persist: action != null && MediaQuery.accessibleNavigationOf(context),
        action: action,
      ),
    );
  }
}
