// DROP-IN REPLACEMENT  ->  lib/widgets/custom_button.dart
//
// What changed
//  * Text/spinner colour is AppColors.onPrimary (dark teal text on the dark-theme teal, white on
//    the light-theme deep teal): both >= 5.4:1. Before: white on #2DD4BF = 1.9:1 (fails WCAG).
//  * Height is a MINIMUM, so large fonts and long labels grow the button instead of overflowing.
//  * Loading keeps the button's colour (not the greyed disabled look) and announces itself.
//  * Same constructor, same behaviour otherwise.
import 'package:material_ui/material_ui.dart';

import '../utils/app_colors.dart';

class CustomButton extends StatelessWidget {
  final String text;
  final VoidCallback? onPressed;
  final bool isLoading;
  final bool isEnabled;
  final Color? backgroundColor;
  final Color? textColor;
  final double? width;
  final double height;
  final EdgeInsetsGeometry? padding;
  final BorderRadius? borderRadius;

  const CustomButton({
    Key? key,
    required this.text,
    this.onPressed,
    this.isLoading = false,
    this.isEnabled = true,
    this.backgroundColor,
    this.textColor,
    this.width,
    this.height = 50.0,
    this.padding,
    this.borderRadius,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bool disabled = !isEnabled || isLoading || onPressed == null;
    final bg = backgroundColor ?? AppColors.primary;
    final fg = textColor ?? AppColors.onPrimary;

    return Semantics(
      button: true,
      enabled: !disabled,
      label: isLoading ? '$text, loading' : text,
      excludeSemantics: true,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: height, minWidth: width ?? double.infinity),
        child: ElevatedButton(
          onPressed: disabled ? null : onPressed,
          style: ElevatedButton.styleFrom(
            backgroundColor: bg,
            foregroundColor: fg,
            // Loading keeps its colour; a plain disabled button is dimmed.
            disabledBackgroundColor: isLoading ? bg : scheme.onSurface.withValues(alpha: 0.12),
            disabledForegroundColor: isLoading ? fg : scheme.onSurface.withValues(alpha: 0.38),
            elevation: disabled ? 0 : 2,
            shadowColor: bg.withValues(alpha: 0.3),
            minimumSize: Size(width ?? 64, height),
            shape: RoundedRectangleBorder(borderRadius: borderRadius ?? BorderRadius.circular(12)),
            padding: padding ?? const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          ),
          child: isLoading
              ? SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2, valueColor: AlwaysStoppedAnimation<Color>(fg)),
                )
              : Text(
                  text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                ),
        ),
      ),
    );
  }
}
