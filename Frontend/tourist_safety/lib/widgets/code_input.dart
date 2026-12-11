import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/theme/tokens.dart';

/// A one-time code as [length] boxes (spec §5.19). One real text field sits under the boxes, so the
/// keyboard's code suggestion, a paste and backspace all behave as in any field: a pasted or autofilled
/// code fills every box, and [onCompleted] runs once when the last digit lands. Only digits go in.
class CodeInput extends StatefulWidget {
  const CodeInput({
    super.key,
    required this.length,
    required this.onCompleted,
    this.onChanged,
    this.enabled = true,
    this.errorText,
    this.controller,
    this.autofocus = true,
  });

  final int length;
  final ValueChanged<String> onCompleted;
  final ValueChanged<String>? onChanged;
  final bool enabled;
  final String? errorText;

  /// Optional, to clear or read the code from outside.
  final TextEditingController? controller;
  final bool autofocus;

  @override
  State<CodeInput> createState() => _CodeInputState();
}

class _CodeInputState extends State<CodeInput> {
  late final TextEditingController _own = TextEditingController();
  final _focus = FocusNode();
  String? _completed; // the code last reported, so one code completes once

  TextEditingController get _c => widget.controller ?? _own;

  @override
  void initState() {
    super.initState();
    _c.addListener(_changed);
    _focus.addListener(() => setState(() {}));
  }

  @override
  void didUpdateWidget(CodeInput old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      (old.controller ?? _own).removeListener(_changed);
      _c.addListener(_changed);
    }
  }

  @override
  void dispose() {
    _c.removeListener(_changed);
    _own.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _changed() {
    final v = _c.text;
    if (v.length < widget.length) _completed = null;
    setState(() {});
  }

  void _onChanged(String v) {
    widget.onChanged?.call(v);
    if (v.length == widget.length && _completed != v) {
      _completed = v;
      widget.onCompleted(v);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final text = _c.text;
    final error = widget.errorText;
    final focused = _focus.hasFocus && widget.enabled;
    // The box the next digit goes into; the last box once all are filled.
    final at = text.length.clamp(0, widget.length - 1);

    final boxes = Row(
      children: [
        for (var i = 0; i < widget.length; i++) ...[
          if (i > 0) SizedBox(width: i == widget.length ~/ 2 ? AppSpacing.md : AppSpacing.sm),
          Expanded(
            child: AnimatedContainer(
              duration: AppMotion.short,
              height: 56,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest.withValues(alpha: widget.enabled ? 0.6 : 0.3),
                borderRadius: AppRadii.mdAll,
                border: Border.all(
                  color: error != null
                      ? scheme.error
                      : focused && i == at
                      ? scheme.primary
                      : scheme.outlineVariant,
                  width: focused && i == at || error != null ? 2 : 1,
                ),
              ),
              child: Text(
                i < text.length ? text[i] : '',
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: widget.enabled ? scheme.onSurface : scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ],
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Stack(
          children: [
            boxes,
            // The real field, invisible, over the boxes: taps focus it, and it owns the keyboard.
            Positioned.fill(
              child: Opacity(
                opacity: 0,
                // Opacity keeps semantics: screen readers find one "code" field.
                child: TextField(
                  controller: _c,
                  focusNode: _focus,
                  enabled: widget.enabled,
                  autofocus: widget.autofocus,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.done,
                  autofillHints: const [AutofillHints.oneTimeCode],
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(widget.length),
                  ],
                  showCursor: false,
                  enableInteractiveSelection: true,
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    filled: false,
                    counterText: '',
                    labelText: '${widget.length}-digit code',
                  ),
                  onChanged: _onChanged,
                ),
              ),
            ),
          ],
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Semantics(
              liveRegion: true,
              child: Text(error, style: theme.textTheme.bodySmall?.copyWith(color: scheme.error)),
            ),
          ),
      ],
    );
  }
}
