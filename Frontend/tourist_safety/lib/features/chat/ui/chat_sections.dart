import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../../../app/theme/tokens.dart';

/// The Chat tab holds Saarthi (the assistant) and Messages (groups and direct chats).
enum ChatSection { saarthi, messages }

abstract final class ChatSections {
  /// The section on show in the Chat tab (kept while the app runs).
  static final current = ValueNotifier<ChatSection>(ChatSection.saarthi);

  /// Shows [section]. Safe from anywhere, a route's builder or redirect included: during a build
  /// the change waits for the end of the frame, so the tab and the switch both follow it (set
  /// mid-build, their rebuilds would fail and leave them disagreeing).
  static void show(ChatSection section) {
    final scheduler = SchedulerBinding.instance;
    if (scheduler.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      scheduler.addPostFrameCallback((_) => current.value = section);
    } else {
      current.value = section;
    }
  }

  /// Unread messages across all conversations.
  static final unread = ValueNotifier<int>(0);

  /// A Saarthi answer finished (or failed) while the user was not looking at it.
  static final assistantUnread = ValueNotifier<bool>(false);
}

/// Targets of the Chat tab's tour: each section has its own switch (both stay alive).
abstract final class ChatTourKeys {
  static final saarthiSwitch = GlobalKey(debugLabel: 'tour-chat-saarthi-switch');
  static final messagesSwitch = GlobalKey(debugLabel: 'tour-chat-messages-switch');
  static final models = GlobalKey(debugLabel: 'tour-chat-models');

  /// The Messages side of the switch on the Messages section (the tour points at the word, not the pill).
  static final messagesSegment = GlobalKey(debugLabel: 'tour-chat-messages-segment');
}

/// The switch as an ordinary row under the top bar, on the page's own background: content scrolls beneath it and
/// nothing hangs off the bar. [height] is what content below it must clear.
class ChatSectionBar extends StatelessWidget {
  const ChatSectionBar({super.key, this.saarthiKey, this.messagesKey, this.segmentKey});

  /// Row height including its padding.
  static const double height = 54;

  final Key? saarthiKey;
  final GlobalKey? messagesKey;
  final Key? segmentKey;

  /// Where the row starts: just under the floating top bar.
  static double topOf(BuildContext context) =>
      MediaQuery.paddingOf(context).top + AppBars.gap + AppBars.topHeight + AppSpacing.xs;

  @override
  Widget build(BuildContext context) => Container(
    height: height,
    color: Theme.of(context).scaffoldBackgroundColor,
    padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.xs, AppSpacing.lg, AppSpacing.sm),
    child: ChatSectionSwitch(key: saarthiKey, messagesKey: messagesKey, expand: true),
  );
}

/// "Saarthi | Messages" switch.
class ChatSectionSwitch extends StatelessWidget {
  const ChatSectionSwitch({super.key, this.messagesKey, this.expand = false});

  /// On the Messages side, for a tour step to point at.
  final GlobalKey? messagesKey;

  /// Two equal halves across the whole width it is given (the top bar), instead of hugging the words.
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ValueListenableBuilder<ChatSection>(
      valueListenable: ChatSections.current,
      builder: (context, section, _) => Container(
        height: expand ? 40 : 36,
        padding: const EdgeInsets.all(AppSpacing.xxs + 1),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: AppRadii.pillAll,
        ),
        child: Row(
          mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
          children: [
            _half(
              ValueListenableBuilder<bool>(
                valueListenable: ChatSections.assistantUnread,
                builder: (context, dot, _) => _Segment(
                  label: 'Saarthi',
                  selected: section == ChatSection.saarthi,
                  section: ChatSection.saarthi,
                  dot: dot,
                ),
              ),
            ),
            _half(
              ValueListenableBuilder<int>(
                valueListenable: ChatSections.unread,
                builder: (context, unread, _) => _Segment(
                  key: messagesKey,
                  label: 'Messages',
                  selected: section == ChatSection.messages,
                  section: ChatSection.messages,
                  badge: unread,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

extension on ChatSectionSwitch {
  Widget _half(Widget child) => expand ? Expanded(child: child) : child;
}

class _Segment extends StatelessWidget {
  const _Segment({
    super.key,
    required this.label,
    required this.selected,
    required this.section,
    this.badge = 0,
    this.dot = false,
  });

  final String label;
  final bool selected;
  final ChatSection section;
  final int badge;
  final bool dot;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fg = selected ? scheme.onPrimary : scheme.onSurfaceVariant;
    return Semantics(
      button: true,
      selected: selected,
      label: badge > 0
          ? '$label, $badge unread'
          : (dot ? '$label, new answer' : label),
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (selected) return;
          HapticFeedback.selectionClick();
          ChatSections.current.value = section;
        },
        child: AnimatedContainer(
          duration: AppMotion.medium,
          curve: AppMotion.standard,
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? scheme.primary : Colors.transparent,
            borderRadius: AppRadii.pillAll,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: fg,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (dot && !selected) ...[
                const SizedBox(width: AppSpacing.xs),
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: scheme.primary,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
              if (badge > 0) ...[
                const SizedBox(width: AppSpacing.xs),
                Container(
                  constraints: const BoxConstraints(minWidth: 18),
                  height: 18,
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.xs,
                  ),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: selected ? scheme.onPrimary : scheme.primary,
                    borderRadius: AppRadii.pillAll,
                  ),
                  child: Text(
                    badge > 99 ? '99+' : '$badge',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: selected ? scheme.primary : scheme.onPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
