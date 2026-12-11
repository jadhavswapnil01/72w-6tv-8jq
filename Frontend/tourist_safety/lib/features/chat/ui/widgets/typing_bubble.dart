import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/theme/tokens.dart';
import '../../../people/person_avatar.dart';
import 'group_avatar.dart' show SaarthiMark;
import 'message_bubble.dart' show bubbleShadow, receivedBubble, senderColor;
import 'typing_dots.dart';

/// Who is typing, as a small bubble at the newest end of the conversation (spec §5.21): shaped and
/// placed like a message from them, with three dots for the words. In a group it carries their photo
/// and a name line; Saarthi writing an answer uses the same bubble in Saarthi's colours.
class TypingBubble extends StatelessWidget {
  const TypingBubble({
    super.key,
    required this.typists,
    required this.group,
    this.saarthi = false,
  });

  /// Member id -> name, in the order they started typing. Unused when [saarthi].
  final Map<String, String> typists;
  final bool group;
  final bool saarthi;

  /// What a screen reader says, and the name line in a group.
  static String names(List<String> names) => switch (names.length) {
    0 => '',
    1 => names.single,
    2 => '${names[0]} and ${names[1]}',
    _ => '${names.length} people',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final people = typists.entries.toList();
    final who = names([for (final p in people) p.value]);
    final first = people.isEmpty ? null : people.first;
    final background = saarthi
        ? scheme.tertiaryContainer
        : receivedBubble(scheme);
    final ink = saarthi ? scheme.onTertiaryContainer : scheme.onSurface;

    final String? label = saarthi ? 'Saarthi' : (group ? who : null);
    final Color labelColor = saarthi
        ? scheme.tertiary
        : people.length == 1
        ? senderColor(first!.key, theme.brightness)
        : scheme.onSurfaceVariant;

    const big = Radius.circular(18);
    final bubble = Container(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.md + 2,
        label == null ? AppSpacing.md + 1 : AppSpacing.sm,
        AppSpacing.md + 2,
        AppSpacing.md + 1,
      ),
      decoration: BoxDecoration(
        color: background,
        borderRadius: const BorderRadius.only(
          topLeft: big,
          topRight: big,
          bottomLeft: Radius.circular(4),
          bottomRight: big,
        ),
        border: saarthi
            ? Border.all(color: scheme.tertiary.withValues(alpha: 0.25))
            : null,
        boxShadow: bubbleShadow(scheme),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (label != null)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.xs + 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (saarthi) ...[
                    Icon(Iconsax.magic_star, size: 13, color: labelColor),
                    const SizedBox(width: AppSpacing.xs),
                  ],
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: labelColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          TypingDots(color: ink.withValues(alpha: 0.72), size: 7),
        ],
      ),
    );

    final Widget? avatar = !group
        ? null
        : saarthi
        ? const SaarthiMark(radius: 14)
        : first == null
        ? null
        : PersonAvatar(id: first.key, name: first.value, radius: 14);

    return Semantics(
      liveRegion: true,
      label: saarthi
          ? 'Saarthi is writing'
          : people.length > 1
          ? '$who are typing'
          : who.isEmpty
          ? 'Typing'
          : '$who is typing',
      child: ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm - 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (group) ...[
                SizedBox(width: 28, child: avatar),
                const SizedBox(width: AppSpacing.xs + 2),
              ],
              Flexible(child: bubble),
            ],
          ),
        ),
      ),
    );
  }
}

/// The typing bubbles at the newest end of a conversation: they grow in and shrink away, so the
/// messages above move smoothly instead of jumping.
class TypingSlot extends StatelessWidget {
  const TypingSlot({
    super.key,
    required this.typists,
    required this.group,
    required this.saarthi,
  });

  final Map<String, String> typists;
  final bool group;
  final bool saarthi;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    final duration = still ? Duration.zero : AppMotion.medium;
    return AnimatedSize(
      duration: duration,
      curve: AppMotion.standard,
      alignment: Alignment.bottomLeft,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Swap(
            duration: duration,
            child: saarthi
                ? TypingBubble(
                    key: const ValueKey('saarthi'),
                    typists: const {},
                    group: group,
                    saarthi: true,
                  )
                : null,
          ),
          _Swap(
            duration: duration,
            child: typists.isEmpty
                ? null
                : TypingBubble(
                    // A new first typist is a new bubble (new photo, new colour).
                    key: ValueKey(typists.keys.first),
                    typists: typists,
                    group: group,
                  ),
          ),
        ],
      ),
    );
  }
}

class _Swap extends StatelessWidget {
  const _Swap({required this.duration, this.child});

  final Duration duration;
  final Widget? child;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: duration,
    switchInCurve: AppMotion.enter,
    switchOutCurve: AppMotion.exit,
    layoutBuilder: (current, previous) => Stack(
      alignment: Alignment.bottomLeft,
      children: [...previous, ?current],
    ),
    transitionBuilder: (child, a) => FadeTransition(
      opacity: a,
      child: ScaleTransition(
        scale: Tween(begin: 0.85, end: 1.0).animate(a),
        alignment: Alignment.bottomLeft,
        child: child,
      ),
    ),
    child: child ?? const SizedBox.shrink(),
  );
}
