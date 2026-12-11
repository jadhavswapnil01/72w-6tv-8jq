// lib/widgets/custom_text_field.dart
import 'package:material_ui/material_ui.dart';

class CustomTextField extends StatelessWidget {
  final String hintText;
  final IconData? prefixIcon;
  final Widget? suffixIcon;
  final TextEditingController? controller;
  final TextInputType? keyboardType;
  final String? Function(String?)? validator;
  final bool obscureText;
  final void Function(String)? onChanged;
  final bool enabled;
  final int? maxLength;
  final int? maxLines;
  final FocusNode? focusNode;
  final TextInputAction? textInputAction;
  final Iterable<String>? autofillHints;
  final void Function(String)? onFieldSubmitted;
  final bool autofocus;
  final TextCapitalization textCapitalization;

  const CustomTextField({
    Key? key,
    required this.hintText,
    this.prefixIcon,
    this.suffixIcon,
    this.controller,
    this.keyboardType,
    this.validator,
    this.obscureText = false,
    this.onChanged,
    this.enabled = true,
    this.maxLength,
    this.maxLines = 1,
    this.focusNode,
    this.textInputAction,
    this.autofillHints,
    this.onFieldSubmitted,
    this.autofocus = false,
    this.textCapitalization = TextCapitalization.none,
  }) : super(key: key);

  /// [hintText] is the field's visible label (spec §5.19: every input has one). The look comes from the
  /// app's input theme, in light and dark. It validates when focus leaves, and clears as you type.
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: TextFormField(
        controller: controller,
        keyboardType: keyboardType,
        validator: validator,
        autovalidateMode: AutovalidateMode.onUnfocus,
        obscureText: obscureText,
        onChanged: onChanged,
        enabled: enabled,
        maxLength: maxLength,
        maxLines: maxLines,
        focusNode: focusNode,
        textInputAction: textInputAction,
        autofillHints: autofillHints,
        onFieldSubmitted: onFieldSubmitted,
        autofocus: autofocus,
        textCapitalization: textCapitalization,
        decoration: InputDecoration(
          labelText: hintText,
          prefixIcon: prefixIcon != null ? Icon(prefixIcon) : null,
          suffixIcon: suffixIcon,
          errorMaxLines: 3,
          counterText: '', // Hide the counter text for maxLength
        ),
      ),
    );
  }
}
