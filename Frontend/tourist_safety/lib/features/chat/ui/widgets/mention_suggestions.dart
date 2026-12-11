import '../../../people/person_avatar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';

import '../../../../app/theme/tokens.dart';
import '../../mentions.dart';

/// Who can be mentioned, shown above the message field while an `@name` is being typed.
/// Choosing one writes the whole name in; nothing shows when nothing matches.
class MentionSuggestions extends StatefulWidget {
  const MentionSuggestions({
    super.key,
    required this.controller,
    required this.focus,
    required this.people,
    required this.saarthi,
  });

  final TextEditingController controller;
  final FocusNode focus;

  /// Everyone else in the conversation.
  final List<ChatPerson> people;

  /// Saarthi answers here (group chats), so it is offered first.
  final bool saarthi;

  @override
  State<MentionSuggestions> createState() => _MentionSuggestionsState();
}

class _MentionSuggestionsState extends State<MentionSuggestions> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
    widget.focus.addListener(_changed);
  }

  @override
  void didUpdateWidget(MentionSuggestions old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_changed);
      widget.controller.addListener(_changed);
    }
    if (old.focus != widget.focus) {
      old.focus.removeListener(_changed);
      widget.focus.addListener(_changed);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    widget.focus.removeListener(_changed);
    super.dispose();
  }

  void _changed() => setState(() {});

  void _choose(MentionAt at, int cursor, MentionCandidate who) {
    HapticFeedback.selectionClick();
    final value = widget.controller.value;
    final r = insertMention(value.text, at, cursor, who);
    widget.controller.value = TextEditingValue(
      text: r.text,
      selection: TextSelection.collapsed(offset: r.cursor),
    );
  }

  @override
  Widget build(BuildContext context) {
    final value = widget.controller.value;
    final cursor = value.selection.isCollapsed
        ? value.selection.baseOffset
        : -1;
    final at = widget.focus.hasFocus ? mentionAt(value.text, cursor) : null;
    final list = at == null
        ? const <MentionCandidate>[]
        : suggestMentions(at.query, widget.people, saarthi: widget.saarthi);
    return AnimatedSize(
      duration: AppMotion.short,
      curve: Curves.easeOutCubic,
      alignment: Alignment.bottomCenter,
      child: list.isEmpty || at == null
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.xs),
              child: _Panel(
                key: const ValueKey('mention-suggestions'),
                query: at.query,
                candidates: list,
                onChoose: (who) => _choose(at, cursor, who),
              ),
            ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({
    super.key,
    required this.query,
    required this.candidates,
    required this.onChoose,
  });

  final String query;
  final List<MentionCandidate> candidates;
  final ValueChanged<MentionCandidate> onChoose;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHigh,
      elevation: 3,
      shadowColor: Colors.black54,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.lgAll,
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.4)),
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        // About four rows; more scroll.
        constraints: const BoxConstraints(maxHeight: 236),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
          children: [
            for (final c in candidates)
              _Row(candidate: c, query: query, onTap: () => onChoose(c)),
          ],
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.candidate,
    required this.query,
    required this.onTap,
  });

  final MentionCandidate candidate;
  final String query;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final c = candidate;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
        child: Row(
          children: [
            _Avatar(candidate: c),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text.rich(
                    _matched(
                      c.name,
                      query,
                      theme.textTheme.titleSmall,
                      scheme.primary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (c.saarthi)
                    Text(
                      'Ask the assistant in this chat',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// [name] with the part that matches what was typed in the accent colour.
  static TextSpan _matched(
    String name,
    String query,
    TextStyle? style,
    Color accent,
  ) {
    final q = query.toLowerCase();
    final n = name.toLowerCase();
    var i = q.isEmpty ? -1 : (n.startsWith(q) ? 0 : n.indexOf(' $q'));
    if (i > 0) i += 1; // after the space
    if (i < 0) return TextSpan(text: name, style: style);
    return TextSpan(
      style: style,
      children: [
        TextSpan(text: name.substring(0, i)),
        TextSpan(
          text: name.substring(i, i + q.length),
          style: TextStyle(color: accent, fontWeight: FontWeight.w700),
        ),
        TextSpan(text: name.substring(i + q.length)),
      ],
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar({required this.candidate});

  final MentionCandidate candidate;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (candidate.saarthi) {
      return CircleAvatar(
        radius: 18,
        backgroundColor: scheme.tertiaryContainer,
        child: Icon(
          Iconsax.magic_star,
          size: 18,
          color: scheme.onTertiaryContainer,
        ),
      );
    }
    if (candidate.id case final id?)
      return PersonAvatar(id: id, name: candidate.name, radius: 18);
    final name = candidate.name.trim();
    // A steady colour per person, from the theme's accents.
    final colors = [
      scheme.primaryContainer,
      scheme.secondaryContainer,
      scheme.tertiaryContainer,
    ];
    final ink = [
      scheme.onPrimaryContainer,
      scheme.onSecondaryContainer,
      scheme.onTertiaryContainer,
    ];
    final k = name.codeUnits.fold(0, (a, b) => a + b) % colors.length;
    return CircleAvatar(
      radius: 18,
      backgroundColor: colors[k],
      child: Text(
        name.isEmpty ? '?' : name.characters.first.toUpperCase(),
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
          color: ink[k],
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
