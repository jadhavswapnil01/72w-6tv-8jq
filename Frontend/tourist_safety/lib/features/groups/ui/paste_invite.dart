// Joining a group without a camera: the invite link from a message, typed or pasted.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/ui/presentation.dart';
import '../group_invite.dart';

/// Asks for an invite link and returns its token; null when dismissed. A copied invite is already filled in.
Future<String?> askForInvite(BuildContext context) async {
  String copied = '';
  try {
    copied = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
  } catch (_) {} // no clipboard: the field starts empty
  if (!context.mounted) return null;
  return showQuickCard<String>(
    context,
    builder: (_) => PasteInviteCard(initial: GroupInvite.isLink(copied) ? copied.trim() : ''),
  );
}

class PasteInviteCard extends StatefulWidget {
  const PasteInviteCard({super.key, this.initial = ''});

  final String initial;

  @override
  State<PasteInviteCard> createState() => _PasteInviteCardState();
}

class _PasteInviteCardState extends State<PasteInviteCard> {
  late final _text = TextEditingController(text: widget.initial);
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final t = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim() ?? '';
    if (!mounted) return;
    setState(() {
      _error = t.isEmpty ? 'Nothing copied yet. Copy the invite first.' : null;
      if (t.isNotEmpty) _text.text = t;
    });
  }

  void _join() {
    final token = GroupInvite.tokenFrom(_text.text);
    if (token == null) {
      setState(() => _error = 'That is not an invite. Copy the whole link and try again.');
      return;
    }
    Navigator.pop(context, token);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('Paste an invite', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: AppSpacing.md),
        TextField(
          controller: _text,
          autofocus: widget.initial.isEmpty,
          minLines: 1,
          maxLines: 3,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.go,
          onSubmitted: (_) => _join(),
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
          decoration: InputDecoration(
            labelText: 'Invite link',
            errorText: _error,
            errorMaxLines: 2,
            suffixIcon: IconButton(
              tooltip: 'Paste',
              icon: const Icon(Icons.content_paste_rounded),
              onPressed: () => unawaited(_paste()),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        FilledButton(onPressed: _join, child: const Text('Join group')),
      ],
    );
  }
}
