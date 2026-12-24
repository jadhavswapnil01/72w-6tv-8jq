// NEW FILE  ->  lib/widgets/app_feedback.dart
//
// One place for feedback: snackbars (with haptics), confirm dialogs that cannot overflow, and an
// info bottom sheet. Replaces the ~20 copy-pasted `_showSnackBar` methods and the plain-information
// AlertDialogs.
//
// To migrate a screen with a private `_showSnackBar(String message, {required bool isError})`,
// keep its name and swap only the body (so no call site changes):
//
//   void _showSnackBar(String message, {required bool isError}) =>
//       AppFeedback.show(context, message, kind: isError ? FeedbackKind.error : FeedbackKind.success);
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';

import '../app/theme/tokens.dart';
import '../utils/app_colors.dart';

enum FeedbackKind { success, error, warning, info }

abstract final class AppFeedback {
  /// How much of the screen's bottom a card covers now (the map sets this): messages float above it instead of
  /// hiding its buttons.
  static double Function()? lift;

  static void show(
    BuildContext context,
    String message, {
    FeedbackKind kind = FeedbackKind.info,
    SnackBarAction? action,
    Duration? duration,
    bool haptic = true,
  }) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    showOn(messenger, message, kind: kind, action: action, duration: duration, haptic: haptic);
  }

  /// The same, on a messenger held from before (a result that arrives after its screen has closed).
  static void showOn(
    ScaffoldMessengerState messenger,
    String message, {
    FeedbackKind kind = FeedbackKind.info,
    SnackBarAction? action,
    Duration? duration,
    bool haptic = true,
  }) {
    if (!messenger.mounted) return;
    final (IconData icon, Color color) = switch (kind) {
      FeedbackKind.success => (Iconsax.tick_circle, AppColors.success),
      FeedbackKind.error => (Iconsax.close_circle, AppColors.error),
      FeedbackKind.warning => (Iconsax.warning_2, AppColors.warning),
      FeedbackKind.info => (Iconsax.info_circle, AppColors.info),
    };
    if (haptic) {
      switch (kind) {
        case FeedbackKind.error:
          unawaited(HapticFeedback.lightImpact());
        case FeedbackKind.success:
          unawaited(HapticFeedback.lightImpact());
        case FeedbackKind.warning || FeedbackKind.info:
          unawaited(HapticFeedback.selectionClick());
      }
    }
    final above = lift?.call() ?? 0;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: above > 0 ? SnackBarBehavior.floating : null,
          margin: above > 0 ? EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, above) : null,
          content: Row(
            children: [
              Icon(icon, size: 20, color: color),
              const SizedBox(width: AppSpacing.md),
              Expanded(child: Text(message, maxLines: 4, overflow: TextOverflow.ellipsis)),
            ],
          ),
          action: action,
          // A button gets time to be reached, then the message goes; by itself it would stay until swiped away. A screen reader keeps it.
          persist: action != null && MediaQuery.accessibleNavigationOf(messenger.context),
          duration: duration ?? Duration(seconds: action != null ? 6 : kind == FeedbackKind.error ? 4 : 2),
        ),
      );
  }

  static void success(BuildContext c, String m, {SnackBarAction? action}) =>
      show(c, m, kind: FeedbackKind.success, action: action);
  static void error(BuildContext c, String m, {SnackBarAction? action}) =>
      show(c, m, kind: FeedbackKind.error, action: action);
  static void warning(BuildContext c, String m, {SnackBarAction? action}) =>
      show(c, m, kind: FeedbackKind.warning, action: action);
  static void info(BuildContext c, String m, {SnackBarAction? action}) =>
      show(c, m, kind: FeedbackKind.info, action: action);

  /// A message fit for a person from a caught error: no stack-ish text, no raw JSON.
  static String friendly(Object e, {String fallback = 'Something went wrong. Try again.'}) {
    final s = e.toString().replaceFirst(RegExp(r'^(Exception|Error):\s*'), '').trim();
    if (s.contains('SocketException') || s.contains('Failed host lookup') || s.contains('ClientException')) {
      return 'No connection. Check your internet and try again.';
    }
    if (s.contains('TimeoutException')) return 'The server is taking too long. Try again.';
    if (s.isEmpty || s.length > 140 || s.contains('{') || s.contains('\n')) return fallback;
    return s;
  }
}

abstract final class AppDialog {
  /// A confirmation. `scrollable: true` so it cannot overflow at large font sizes or on short
  /// screens (AlertDialog does not scroll its content by default).
  static Future<bool> confirm(
    BuildContext context, {
    required String title,
    required String message,
    String confirmLabel = 'Confirm',
    String cancelLabel = 'Cancel',
    bool destructive = false,
    IconData? icon,
  }) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        return AlertDialog(
          scrollable: true,
          icon: icon == null ? null : Icon(icon, color: destructive ? scheme.error : scheme.primary, size: 28),
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(cancelLabel)),
            FilledButton(
              style: destructive
                  ? FilledButton.styleFrom(backgroundColor: scheme.error, foregroundColor: scheme.onError)
                  : null,
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(confirmLabel),
            ),
          ],
        );
      },
    );
    return ok ?? false;
  }
}

abstract final class AppSheet {
  /// Plain information that does not need a decision: a bottom sheet instead of a dialog
  /// (thumb reach, drag to dismiss, scrolls when the text is large).
  static Future<void> info(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String message,
    Color? color,
    String? note,
    String buttonLabel = 'Got it',
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final scheme = theme.colorScheme;
        final tint = color ?? scheme.primary;
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(AppSpacing.xl, AppSpacing.sm, AppSpacing.xl, AppSpacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(color: tint.withValues(alpha: 0.14), shape: BoxShape.circle),
                    child: Icon(icon, color: tint, size: 22),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Text(title, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.lg),
              Text(message, style: theme.textTheme.bodyLarge?.copyWith(height: 1.45)),
              if (note != null) ...[
                const SizedBox(height: AppSpacing.lg),
                Container(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHigh,
                    borderRadius: AppRadii.mdAll,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Iconsax.info_circle, size: 18, color: scheme.onSurfaceVariant),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(
                        child: Text(note, style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.xl),
              SizedBox(
                width: double.infinity,
                child: FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(buttonLabel)),
              ),
            ],
          ),
        );
      },
    );
  }
}
