// lib/features/feedback/helpful_bar.dart
//
// Two small thumbs, the same everywhere something smart is shown. Up is one tap; down is one tap too, and asks what was
// wrong: one more tap on a reason that fits the place, or a line of their own.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/app_layout.dart';
import '../../app/theme/tokens.dart';
import '../../core/ui/presentation.dart';
import '../../utils/app_colors.dart';
import '../../widgets/app_feedback.dart';
import 'thumbs.dart';

class HelpfulBar extends StatefulWidget {
  const HelpfulBar({
    super.key,
    required this.place,
    required this.subject,
    this.label,
    this.flowId,
    this.about,
    this.shown,
    this.size = 17,
  });

  final SmartPlace place;

  /// What the thumb is about, the same each time this thing is shown: a message, a zone, a guide part.
  final String subject;

  /// A short question before the thumbs ("Was this right for you?"). None where the thumbs explain themselves.
  final String? label;

  /// How the server got to it, when it said so.
  final String? flowId;
  final String? about;

  /// What was on the screen, for things the server did not make in one go. Read when a thumb is tapped.
  final Map<String, Object?> Function()? shown;
  final double size;

  @override
  State<HelpfulBar> createState() => _HelpfulBarState();
}

class _HelpfulBarState extends State<HelpfulBar> {
  final _thumbs = Thumbs.instance;

  /// What a thumb did, in place of the question.
  String? _note;

  @override
  void initState() {
    super.initState();
    unawaited(_thumbs.load());
  }

  /// Where the question stood, or else at the bottom of the screen. False inside a card: what is written at the bottom
  /// of the screen lies behind it.
  bool _say(String text) {
    if (!mounted) return false;
    if (widget.label != null) {
      setState(() => _note = text);
      return true;
    }
    if (ModalRoute.of(context) is PopupRoute) return false;
    AppFeedback.show(
      context,
      text,
      kind: FeedbackKind.success,
      haptic: false,
      duration: Duration(seconds: text.length > 60 ? 6 : 2),
    );
    return true;
  }

  Future<void> _give({required bool up, String? reason, String? text}) => _thumbs.give(
    widget.place,
    widget.subject,
    up: up,
    reason: reason,
    text: text,
    about: widget.about,
    flowId: widget.flowId,
    shown: widget.shown?.call(),
  );

  Future<void> _up() async {
    unawaited(HapticFeedback.lightImpact());
    await _give(up: true);
    if (_thumbs.explained) {
      if (widget.label != null) _say('Thanks for telling Saarthi');
    } else if (_say('Thanks. $goesAlong')) {
      unawaited(_thumbs.explain());
    }
  }

  Future<void> _down(Said? said) async {
    unawaited(HapticFeedback.lightImpact());
    if (said?.up ?? true) unawaited(_give(up: false));
    unawaited(_thumbs.explain()); // the card says it
    final more = await showQuickCard<(String?, String?)>(
      context,
      builder: (_) => ReasonsCard(place: widget.place, chosen: said?.reason),
    );
    if (more == null) return;
    final (reason, text) = more;
    await _give(up: false, reason: reason, text: text);
    final does = widget.place.reasons.where((r) => r.id == reason).firstOrNull?.thanks;
    _say(does == null ? 'Thanks, that helps.' : 'Thanks. $does');
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: _thumbs.given,
    builder: (context, given, _) {
      final said = given[Thumbs.idOf(widget.place, widget.subject)];
      final up = _ThumbButton(
        icon: Iconsax.like_1,
        given: Iconsax.like_15,
        tip: 'Helpful',
        on: said?.up ?? false,
        size: widget.size,
        onTap: () => unawaited(_up()),
      );
      final down = _ThumbButton(
        icon: Iconsax.dislike,
        given: Iconsax.dislike5,
        tip: 'Not helpful',
        on: !(said?.up ?? true),
        size: widget.size,
        onTap: () => unawaited(_down(said)),
      );
      final label = widget.label;
      return Row(
        mainAxisSize: label == null ? MainAxisSize.min : MainAxisSize.max,
        children: [
          if (label != null)
            Expanded(
              child: Text(
                _note ?? (said == null ? label : 'Thanks for telling Saarthi'),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, height: 1.3, color: AppColors.textSecondary),
              ),
            ),
          up,
          down,
        ],
      );
    },
  );
}

/// The same reasons where no thumbs stand: for something that was put away.
Future<void> tellWhy(BuildContext context, SmartPlace place, String subject, {Map<String, Object?>? shown}) async {
  final thumbs = Thumbs.instance;
  await thumbs.load();
  if (!context.mounted) return;
  unawaited(thumbs.explain()); // the card says it
  final more = await showQuickCard<(String?, String?)>(context, builder: (_) => ReasonsCard(place: place));
  if (more == null) return;
  await thumbs.give(place, subject, up: false, reason: more.$1, text: more.$2, shown: shown);
}

/// The sentence that tells once what a thumb takes along.
const goesAlong =
    'How Saarthi got to this goes along, without names or phone numbers. It is kept for a year, so it can be put right.';

class _ThumbButton extends StatelessWidget {
  const _ThumbButton({
    required this.icon,
    required this.given,
    required this.tip,
    required this.on,
    required this.size,
    required this.onTap,
  });

  final IconData icon;
  final IconData given;
  final String tip;
  final bool on;
  final double size;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tip,
    isSelected: on,
    onPressed: onTap,
    visualDensity: VisualDensity.compact,
    iconSize: size,
    color: AppColors.textSecondary,
    icon: AnimatedSwitcher(
      duration: AppLayout.motion(context, AppMotion.medium),
      switchInCurve: Curves.easeOutBack,
      transitionBuilder: (child, a) => ScaleTransition(scale: a, child: child),
      child: Icon(on ? given : icon, key: ValueKey(on), color: on ? AppColors.primary : null),
    ),
  );
}

/// What was wrong: one tap sends it. A line of their own is there for who wants to say more.
class ReasonsCard extends StatefulWidget {
  const ReasonsCard({super.key, required this.place, this.chosen});

  final SmartPlace place;
  final String? chosen;

  @override
  State<ReasonsCard> createState() => _ReasonsCardState();
}

class _ReasonsCardState extends State<ReasonsCard> {
  final _line = TextEditingController();

  @override
  void dispose() {
    _line.dispose();
    super.dispose();
  }

  void _send(String? reason) {
    HapticFeedback.selectionClick();
    final text = _line.text.trim();
    Navigator.pop(context, (reason, text.isEmpty ? null : text));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('What was wrong?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        const SizedBox(height: AppSpacing.md),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            for (final r in widget.place.reasons)
              ChoiceChip(
                avatar: Icon(r.icon, size: 16, color: AppColors.primary),
                label: Text(r.label),
                showCheckmark: false,
                selected: r.id == widget.chosen,
                onSelected: (_) => _send(r.id),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        TextField(
          controller: _line,
          maxLength: 600,
          minLines: 1,
          maxLines: 4,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
            hintText: 'Or say it in your own words',
            counterText: '',
            suffixIcon: ValueListenableBuilder(
              valueListenable: _line,
              builder: (_, v, _) => IconButton(
                tooltip: 'Send',
                onPressed: v.text.trim().isEmpty ? null : () => _send(widget.chosen),
                icon: const Icon(Iconsax.send_1, size: 20),
              ),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Iconsax.lock_1, size: 13, color: scheme.onSurfaceVariant),
            const SizedBox(width: AppSpacing.xs + 2),
            Expanded(
              child: Text(goesAlong, style: TextStyle(fontSize: 11.5, height: 1.35, color: scheme.onSurfaceVariant)),
            ),
          ],
        ),
      ],
    );
  }
}
