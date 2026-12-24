import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../../../app/theme/app_layout.dart';
import '../../../app/theme/tokens.dart';
import '../../../app/tour/spots.dart';
import '../../../app/tour/tour.dart';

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

/// "Saarthi | Messages": two halves as wide as the wider word needs, and a thumb that slides to the one on show.
class ChatSectionSwitch extends StatelessWidget {
  const ChatSectionSwitch({super.key, this.inTour = false});

  static const double height = 38;

  /// The tour points at the Messages side of this one (each section has its own switch).
  final bool inTour;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ValueListenableBuilder<ChatSection>(
      valueListenable: ChatSections.current,
      builder: (context, section, _) => Container(
        height: height,
        padding: const EdgeInsets.all(AppSpacing.xxs + 1),
        decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: AppRadii.pillAll),
        child: IntrinsicWidth(
          child: Stack(
            alignment: Alignment.center,
            children: [
              Positioned.fill(
                child: AnimatedAlign(
                  duration: AppLayout.motion(context, AppMotion.medium),
                  curve: AppMotion.standard,
                  alignment: section == ChatSection.saarthi ? AlignmentDirectional.centerStart : AlignmentDirectional.centerEnd,
                  child: FractionallySizedBox(
                    widthFactor: 0.5,
                    heightFactor: 1,
                    child: DecoratedBox(
                      decoration: BoxDecoration(color: scheme.primary, borderRadius: AppRadii.pillAll),
                    ),
                  ),
                ),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: ValueListenableBuilder<bool>(
                      valueListenable: ChatSections.assistantUnread,
                      builder: (context, dot, _) => _Segment(
                        label: 'Saarthi',
                        selected: section == ChatSection.saarthi,
                        section: ChatSection.saarthi,
                        dot: dot,
                      ),
                    ),
                  ),
                  Expanded(
                    child: ValueListenableBuilder<int>(
                      valueListenable: ChatSections.unread,
                      builder: (context, unread, _) {
                        final side = _Segment(
                          label: 'Messages',
                          selected: section == ChatSection.messages,
                          section: ChatSection.messages,
                          badge: unread,
                        );
                        return inTour ? TourSpot(Spots.messages, child: side) : side;
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Segment extends StatelessWidget {
  const _Segment({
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
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md + 2),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AnimatedDefaultTextStyle(
                duration: AppLayout.motion(context, AppMotion.medium),
                style: theme.textTheme.labelLarge!.copyWith(color: fg, fontWeight: FontWeight.w600),
                child: Text(label, maxLines: 1),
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
