import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';

import '../../mentions.dart' show mentionMark, mentionParts;

import '../../../../app/theme/tokens.dart';
import '../../../../utils/app_colors.dart';
import 'package:saarthi_core/saarthi_core.dart' show SaarthiCore, SystemSetting;
import '../../data/chat_models.dart';
import '../chat_format.dart';

/// Who wrote a Saarthi answer: the backend, or the model on someone's phone.
String saarthiLabel(ChatMessage m, {required String meId}) {
  if (m.origin != ChatOrigin.localAi) return 'Saarthi';
  if (m.senderId == meId) return 'Saarthi, on your phone';
  return "Saarthi, on ${m.senderName ?? 'a member'}'s phone";
}

/// A sender's own colour for their name in a group, steady across sessions: a hue from their
/// id, light on dark and deep on light so it reads on the bubble.
Color senderColor(String id, Brightness brightness) {
  var h = 0;
  for (final c in id.codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  final hue = (h % 360).toDouble();
  return HSLColor.fromAHSL(
    1,
    hue,
    0.62,
    brightness == Brightness.dark ? 0.72 : 0.36,
  ).toColor();
}

/// One message in a conversation. Messages in a run from one person sit close, with the corner
/// on their side drawn in ([first], [last]); the time and how it went sit at the bubble's end.
/// Someone else's bubble: white on the light chat background, where the raised grey was the same as the
/// background; the raised grey on dark.
Color receivedBubble(ColorScheme scheme) =>
    scheme.brightness == Brightness.light
    ? scheme.surface
    : scheme.surfaceContainerHigh;

/// A light lift under bubbles on the light background (none on dark, where the colour carries it).
List<BoxShadow>? bubbleShadow(ColorScheme scheme) =>
    scheme.brightness == Brightness.light
    ? const [
        BoxShadow(
          color: Color(0x1A0F172A),
          blurRadius: 2,
          offset: Offset(0, 1),
        ),
      ]
    : null;

class MessageBubble extends StatelessWidget {
  const MessageBubble({
    super.key,
    required this.message,
    required this.meId,
    required this.showName,
    this.voice,
    this.onRetry,
    this.mentionNames = const [],
    this.indent = false,
    this.avatar,
    this.first = true,
    this.last = true,
  });

  /// In a group, others' messages sit beside a column for the sender's photo, shown with the
  /// last message of a run ([avatar]); the others keep the space so the run lines up.
  final bool indent;
  final Widget? avatar;

  /// First and last of a run of messages from one sender.
  final bool first;
  final bool last;

  final ChatMessage message;
  final String meId;

  /// The sender's name above the bubble (a group, first of a run).
  final bool showName;

  /// The voice note player, for voice messages.
  final Widget? voice;
  final VoidCallback? onRetry;

  /// Names that stand out when @mentioned (the conversation's members).
  final List<String> mentionNames;

  @override
  Widget build(BuildContext context) {
    final m = message;
    if (m.kind == ChatKind.system) return _Note(text: m.body ?? '');
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ai = m.kind == ChatKind.ai;
    final mine = m.senderId == meId && !ai;
    final background = ai
        ? scheme.tertiaryContainer
        : mine
        ? scheme.primaryContainer
        : receivedBubble(scheme);
    final ink = ai
        ? scheme.onTertiaryContainer
        : mine
        ? scheme.onPrimaryContainer
        : scheme.onSurface;
    const big = Radius.circular(18);
    const joined = Radius.circular(6);
    const tail = Radius.circular(4);
    // The sender's side: joined to the bubbles above and below in a run, a small tail on the last.
    final top = first ? big : joined;
    final bottom = last ? tail : joined;
    final label = ai
        ? saarthiLabel(m, meId: meId)
        : (showName && !mine ? m.senderName ?? 'Someone' : null);
    final labelColor = ai
        ? scheme.tertiary
        : senderColor(m.senderId, theme.brightness);

    final meta = Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xxs),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            messageTime(
              m.createdAt,
              use24h: MediaQuery.alwaysUse24HourFormatOf(context),
            ),
            style: theme.textTheme.labelSmall?.copyWith(
              color: ink.withValues(alpha: 0.62),
              fontSize: 11,
            ),
          ),
          if (mine) ...[
            const SizedBox(width: AppSpacing.xs),
            _StateIcon(state: m.state, color: ink.withValues(alpha: 0.7)),
          ],
        ],
      ),
    );

    final bubble = Container(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.md - 2,
        AppSpacing.xs + 2,
      ),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.only(
          topLeft: mine ? big : top,
          topRight: mine ? top : big,
          bottomLeft: mine ? big : bottom,
          bottomRight: mine ? bottom : big,
        ),
        border: ai
            ? Border.all(color: scheme.tertiary.withValues(alpha: 0.25))
            : null,
        boxShadow: bubbleShadow(scheme),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (label != null)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.xxs),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (ai) ...[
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
          if (m.kind == ChatKind.voice && voice != null) ...[
            voice!,
            Align(alignment: Alignment.centerRight, child: meta),
          ] else
            // The time sits beside a short message and under the end of a long one.
            Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.end,
              spacing: AppSpacing.sm,
              children: [
                Text.rich(
                  TextSpan(
                    children: [
                      for (final p in mentionParts(m.body ?? '', mentionNames))
                        TextSpan(
                          text: p.text,
                          style: p.mention
                              ? TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: mine ? ink : scheme.primary,
                                )
                              : null,
                        ),
                    ],
                  ),
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: ink,
                    fontSize: 15.5,
                    height: 1.35,
                  ),
                ),
                meta,
              ],
            ),
        ],
      ),
    );

    final copyable = GestureDetector(
      onLongPress: m.body == null || m.kind == ChatKind.voice
          ? null
          : () {
              HapticFeedback.selectionClick();
              Clipboard.setData(
                ClipboardData(text: m.body!.replaceAll(mentionMark, '')),
              );
              ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                const SnackBar(
                  content: Text('Copied'),
                  duration: Duration(seconds: 1),
                ),
              );
            },
      child: bubble,
    );

    Widget placed(double maxWidth) => Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth * 0.8),
        child: copyable,
      ),
    );

    return Padding(
      padding: EdgeInsets.only(
        top: first ? AppSpacing.sm - 2 : 1,
        bottom: last ? AppSpacing.sm - 2 : 1,
      ),
      child: Column(
        crossAxisAlignment: mine
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          if (indent && !mine)
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                SizedBox(width: 28, child: avatar),
                const SizedBox(width: AppSpacing.xs + 2),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, c) => placed(c.maxWidth),
                  ),
                ),
              ],
            )
          else
            LayoutBuilder(builder: (context, c) => placed(c.maxWidth)),
          if (mine && m.state == DeliveryState.failed)
            Semantics(
              button: true,
              child: InkWell(
                onTap: onRetry,
                borderRadius: AppRadii.smAll,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.xs,
                    vertical: AppSpacing.xs,
                  ),
                  child: Text(
                    'Not sent. Tap to try again',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.error,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          if (mine && m.state == DeliveryState.waiting)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.xs,
                vertical: AppSpacing.xs,
              ),
              child: ValueListenableBuilder<Map<String, WaitReason>>(
                valueListenable: WaitReasons.instance.notifier,
                builder: (context, reasons, _) {
                  final (text, canTurnOn) = WaitReasons.copy(reasons[m.id]);
                  return Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: AppSpacing.sm,
                    children: [
                      Text(
                        text,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      if (canTurnOn)
                        InkWell(
                          onTap: () => SaarthiCore.openSystemSettings(
                            SystemSetting.bluetooth,
                          ),
                          child: Text(
                            'Turn on',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: scheme.primary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

/// The ticks on my own message (spec §5.20): a clock until it leaves the phone, one tick once it has
/// (the server or phones nearby have it), two once every recipient's phone has it, two blue once they
/// have all read it. Changes cross-fade with a small pop.
class _StateIcon extends StatelessWidget {
  const _StateIcon({required this.state, required this.color});

  final DeliveryState state;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (icon, label) = switch (state) {
      DeliveryState.sending => (Icons.schedule_rounded, 'Sending'),
      DeliveryState.waiting => (Icons.schedule_rounded, 'Waiting for internet'),
      DeliveryState.nearby => (
        Icons.done_rounded,
        'Sent to people nearby over Bluetooth',
      ),
      DeliveryState.sent => (Icons.done_rounded, 'Sent'),
      DeliveryState.delivered => (Icons.done_all_rounded, 'Delivered'),
      DeliveryState.read => (Icons.done_all_rounded, 'Read'),
      DeliveryState.failed => (Icons.error_outline_rounded, 'Not sent'),
      DeliveryState.received => (Icons.done_rounded, 'Sent'),
    };
    final tint = switch (state) {
      DeliveryState.failed => theme.colorScheme.error,
      DeliveryState.read => AppColors.readTickFor(theme.brightness),
      _ => color,
    };
    final still = MediaQuery.disableAnimationsOf(context);
    return Tooltip(
      message: label,
      child: AnimatedSwitcher(
        duration: still ? Duration.zero : AppMotion.medium,
        switchInCurve: AppMotion.enter,
        switchOutCurve: AppMotion.exit,
        transitionBuilder: (child, a) => FadeTransition(
          opacity: a,
          child: ScaleTransition(
            scale: Tween(begin: 0.6, end: 1.0).animate(a),
            child: child,
          ),
        ),
        // The tick's shape and colour together name the state, so a change from grey to blue animates too.
        child: Icon(
          icon,
          key: ValueKey(state),
          size: 15,
          color: tint,
          semanticLabel: label,
        ),
      ),
    );
  }
}

/// A line in the middle of the conversation (Saarthi notes, day headers).
class _Note extends StatelessWidget {
  const _Note({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => DayDivider(label: text);
}

class DayDivider extends StatelessWidget {
  const DayDivider({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.xs,
          ),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: AppRadii.pillAll,
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}
