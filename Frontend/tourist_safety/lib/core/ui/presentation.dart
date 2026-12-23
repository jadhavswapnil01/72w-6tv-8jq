// lib/core/ui/presentation.dart
//
// The presentation patterns for "how much screen does this need" (see docs/navigation_patterns.md):
//
//   a glance  (member info, an invite QR, a quick pick)  -> [showQuickCard]  (bottom card)
//   a decision that must not be missed (SOS, delete)      -> [confirmAction] (dialog)
//   a few more lines of text already on the page          -> [InlineExpand]  (inline expand)
//   a real task with its own back stack                   -> a routed page
import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/app/theme/tokens.dart';
import 'package:tourist_safety/core/ui/fold.dart';

/// A floating, rounded card from the bottom: for information needed only for a moment.
/// Dismissed by dragging, tapping outside or the back gesture. Pop a value to return it.
///
/// [padded] false lets list tiles run edge to edge.
Future<T?> showQuickCard<T>(BuildContext context, {required WidgetBuilder builder, bool padded = true}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: false,
    backgroundColor: Colors.transparent,
    elevation: 0,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (context) => QuickCard(padded: padded, child: builder(context)),
  );
}

class QuickCard extends StatelessWidget {
  const QuickCard({super.key, required this.child, this.padded = true});

  final Widget child;
  final bool padded;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(AppSpacing.md, 0, AppSpacing.md, AppSpacing.md + keyboard),
        child: Material(
          color: scheme.surface,
          shape: RoundedRectangleBorder(borderRadius: AppRadii.xlAll, side: BorderSide(color: scheme.outlineVariant)),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.symmetric(vertical: AppSpacing.md),
                decoration: BoxDecoration(color: scheme.outlineVariant, borderRadius: AppRadii.pillAll),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: padded ? const EdgeInsets.fromLTRB(20, 0, 20, 20) : const EdgeInsets.only(bottom: AppSpacing.sm),
                  child: child,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A short text to type (a description, a note) on a bottom card. Null when dismissed; the
/// trimmed text (possibly empty) when saved.
Future<String?> showTextCard(
  BuildContext context, {
  required String title,
  String? hint,
  String initial = '',
  int maxLength = 300,
  String action = 'Save',
}) {
  return showQuickCard<String>(
    context,
    builder: (context) => _TextCard(title: title, hint: hint, initial: initial, maxLength: maxLength, action: action),
  );
}

class _TextCard extends StatefulWidget {
  const _TextCard({required this.title, required this.hint, required this.initial, required this.maxLength, required this.action});

  final String title;
  final String? hint;
  final String initial;
  final int maxLength;
  final String action;

  @override
  State<_TextCard> createState() => _TextCardState();
}

class _TextCardState extends State<_TextCard> {
  late final TextEditingController _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(widget.title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: AppSpacing.md),
        TextField(
          controller: _text,
          autofocus: true,
          minLines: 2,
          maxLines: 5,
          maxLength: widget.maxLength,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(hintText: widget.hint),
        ),
        const SizedBox(height: AppSpacing.md),
        Row(
          children: [
            Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel'))),
            const SizedBox(width: AppSpacing.md),
            Expanded(child: FilledButton(onPressed: () => Navigator.pop(context, _text.text.trim()), child: Text(widget.action))),
          ],
        ),
      ],
    );
  }
}

/// A decision that must be read: true to go ahead. Use [destructive] for things that cannot be
/// undone (the button turns red).
Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  bool destructive = false,
  IconData? icon,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) {
      final scheme = Theme.of(context).colorScheme;
      return AlertDialog(
        icon: icon == null ? null : Icon(icon, size: 28, color: destructive ? scheme.error : scheme.primary),
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
            style: destructive ? FilledButton.styleFrom(backgroundColor: scheme.error, foregroundColor: scheme.onError) : null,
            onPressed: () => Navigator.pop(context, true),
            child: Text(confirmLabel),
          ),
        ],
      );
    },
  );
  return ok ?? false;
}

/// Text that shows [collapsedLines] and opens in place ("Read more"). Short text is shown as is,
/// with no button. Respects "remove animations".
class InlineExpand extends StatefulWidget {
  const InlineExpand({super.key, required this.text, this.collapsedLines = 3, this.style, this.textAlign});

  final String text;
  final int collapsedLines;
  final TextStyle? style;
  final TextAlign? textAlign;

  @override
  State<InlineExpand> createState() => _InlineExpandState();
}

class _InlineExpandState extends State<InlineExpand> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = widget.style ?? theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final duration = MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.medium;
    return LayoutBuilder(
      builder: (context, box) {
        // Measured with the font the Text below will use (the theme's family), not the engine default.
        final painter = TextPainter(
          text: TextSpan(text: widget.text, style: DefaultTextStyle.of(context).style.merge(style)),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: widget.collapsedLines,
        )..layout(maxWidth: box.maxWidth);
        final overflows = painter.didExceedMaxLines;
        painter.dispose();
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment:
              widget.textAlign == TextAlign.center ? CrossAxisAlignment.center : CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: double.infinity,
              child: AnimatedSize(
                duration: duration,
                curve: AppMotion.enter,
                alignment: Alignment.topCenter,
                child: Text(
                  widget.text,
                  style: style,
                  textAlign: widget.textAlign,
                  maxLines: _open || !overflows ? null : widget.collapsedLines,
                  // An ellipsis with no line limit cuts the text to one line, so only when cut.
                  overflow: _open || !overflows ? TextOverflow.visible : TextOverflow.ellipsis,
                ),
              ),
            ),
            if (overflows)
              TextButton(
                style: widget.textAlign == TextAlign.center
                    ? null
                    : TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
                        visualDensity: VisualDensity.compact,
                      ),
                onPressed: () {
                  if (_open) foldIntoView(this.context, duration: duration);
                  setState(() => _open = !_open);
                },
                child: Text(_open ? 'Show less' : 'Read more'),
              ),
          ],
        );
      },
    );
  }
}
