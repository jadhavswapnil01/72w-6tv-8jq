import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../../app/prompt_coordinator.dart';
import '../../../app/screen_tour.dart';
import '../../../app/swipe_hint.dart';
import '../../../main_screen.dart' show MainShell;
import '../../../app/shell/shell_tabs.dart';
import '../../../services/tour_service.dart';
import '../../ai/assistant/assistant_screen.dart';
import 'chat_sections.dart';
import 'conversations_screen.dart';

/// The Chat tab: Saarthi (the assistant) and Messages in one place. A swipe across the screen
/// switches between them like the switch in the top bar does: in place, with the new section
/// fading in, the screen itself not sliding. Both stay alive, so an answer being written or a
/// scroll position survives switching. Swiping right on Saarthi goes to the tab before.
class ChatTab extends StatefulWidget {
  const ChatTab({
    super.key,
    this.saarthi,
    this.messages,
    this.onSwipePastStart,
    this.onSwipePastEnd,
  });

  /// The sections (the real screens when left out; tests pass their own).
  final Widget? saarthi;
  final Widget? messages;
  final VoidCallback? onSwipePastStart;

  /// A swipe left on Messages: the tab after Chat.
  final VoidCallback? onSwipePastEnd;

  @override
  State<ChatTab> createState() => _ChatTabState();
}

class _ChatTabState extends State<ChatTab> with SingleTickerProviderStateMixin, ScreenTour<ChatTab> {
  /// A swipe: this far, or a quick flick a little way.
  static const _distance = 72.0;
  static const _flick = 700.0;
  static const _flickDistance = 24.0;

  late ChatSection _shown = ChatSections.current.value;

  /// The section coming in: from the right when moving on to Messages, from the left back.
  late final AnimationController _enter = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
    value: 1,
  );
  late final Animation<double> _fade = CurvedAnimation(
    parent: _enter,
    curve: Curves.easeOut,
  );
  double _from = 1;
  double _dragged = 0;

  final TourRunner _tour = TourRunner();

  @override
  void onTourEnded() => _tour.finished();

  @override
  void initState() {
    super.initState();
    ChatSections.current.addListener(_follow);
    if (widget.saarthi == null) {
      _scheduleChatTour();
      TourService.replays.addListener(_scheduleChatTour);
    MainShell.currentTab.addListener(_onTabForTour); // ask again whenever this tab opens
    }
  }

  /// The whole tab: the hint waits for it to finish sliding in before it shows.
  final GlobalKey _anchor = GlobalKey(debugLabel: 'chat-tab');

  /// After the swipe hint: the on-device AI button, on Saarthi only.
  List<TourStep> get _tourSteps => [
        if (_shown == ChatSection.saarthi)
          TourStep(
            ChatTourKeys.models,
            title: 'Works without internet',
            body: 'Download an on-device model here and Saarthi keeps answering when you are offline.',
            circle: true,
          ),
      ];

  /// The first visit: a full-screen hint that shows the swipe between Saarthi and Messages (no
  /// spotlight on the switch), then the on-device AI button.
  Future<void> _runChatTour() async {
    if (!mounted || !await TourService().shouldShow(TourService.chatTour)) {
      _tour.finished();
      return;
    }
    if (!await settledOnScreen(_anchor) || MainShell.currentTab.value != ShellTabs.chat || !mounted) {
      PromptCoordinator.instance.forget((p) => p == 'tour:chat'); // left before it could show: next visit
      _tour.finished();
      return;
    }
    await TourService().markSeen(TourService.chatTour);
    if (!mounted) {
      _tour.finished();
      return;
    }
    await showSwipeHint(
      context,
      left: 'Saarthi',
      right: 'Messages',
      title: 'Swipe to switch',
      body: 'Saarthi answers your safety questions. Messages holds your group and personal chats. '
          'Swipe left or right anywhere on this screen to move between them.',
      onSwiped: (towardsRight) => _select(towardsRight ? ChatSection.messages : ChatSection.saarthi),
    );
    if (!mounted) {
      _tour.finished();
      return;
    }
    if (_tourSteps.isEmpty || !await settledOnScreen(ChatTourKeys.models) || !startTour(_tourSteps)) {
      _tour.finished();
    }
  }

  void _onTabForTour() {
    if (MainShell.currentTab.value == ShellTabs.chat) _scheduleChatTour();
  }

  void _scheduleChatTour() {
    PromptCoordinator.instance.enqueue(PromptTask(
      id: 'tour:chat',
      priority: 43,
      maxWait: const Duration(hours: 1), // waits for the user to open this tab
      ready: () => mounted && MainShell.currentTab.value == ShellTabs.chat,
      run: () => _tour.run(_runChatTour),
    ));
  }

  /// The first time Messages opens: one step on what is special about it.
  void _scheduleMessagesTour() {
    PromptCoordinator.instance.enqueue(PromptTask(
      id: 'tour:messages',
      priority: 42,
      maxWait: const Duration(seconds: 30),
      ready: () =>
          mounted && MainShell.currentTab.value == ShellTabs.chat && _shown == ChatSection.messages && !tourShowing,
      run: () => _tour.run(() async {
        if (!mounted || _shown != ChatSection.messages || !await TourService().shouldShow(TourService.messagesTour)) {
          _tour.finished();
          return;
        }
        if (!await settledOnScreen(_anchor) || _shown != ChatSection.messages || !mounted) {
          PromptCoordinator.instance.forget((p) => p == 'tour:messages');
          _tour.finished();
          return;
        }
        final shown = startTour(
          [
            TourStep(
              ChatTourKeys.messagesSegment,
              title: 'Chats that work offline',
              body: 'Your group and personal chats. With no internet, messages still reach group members '
                  'nearby over Bluetooth, and they stay private.',
            ),
          ],
          seenKey: TourService.messagesTour,
          promptId: 'tour:messages',
        );
        if (!shown) _tour.finished();
      }),
    ));
  }

  @override
  void dispose() {
    TourService.replays.removeListener(_scheduleChatTour);
    MainShell.currentTab.removeListener(_onTabForTour);
    ChatSections.current.removeListener(_follow);
    _enter.dispose();
    super.dispose();
  }

  void _follow() {
    final to = ChatSections.current.value;
    if (to == _shown) return;
    // A tour over the section being left would point at things no longer there.
    dismissTour();
    if (to == ChatSection.messages) _scheduleMessagesTour();
    setState(() {
      _from = to.index > _shown.index ? 1 : -1;
      _shown = to;
    });
    if (MediaQuery.of(context).disableAnimations) {
      _enter.value = 1;
    } else {
      _enter.forward(from: 0);
    }
  }

  void _onDragEnd(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    final dx = _dragged;
    _dragged = 0;
    final swipe =
        dx.abs() >= _distance ||
        (v.abs() >= _flick && dx.abs() >= _flickDistance);
    if (!swipe) return;
    final left = dx < 0;
    switch ((_shown, left)) {
      case (ChatSection.saarthi, true):
        _select(ChatSection.messages);
      case (ChatSection.messages, false):
        _select(ChatSection.saarthi);
      case (ChatSection.saarthi, false):
        HapticFeedback.selectionClick();
        widget.onSwipePastStart?.call();
      case (ChatSection.messages, true):
        HapticFeedback.selectionClick();
        widget.onSwipePastEnd?.call();
    }
  }

  void _select(ChatSection s) {
    HapticFeedback.selectionClick();
    ChatSections.current.value = s;
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      widget.saarthi ?? const AssistantScreen(),
      widget.messages ?? const ConversationsScreen(),
    ];
    return GestureDetector(
      key: _anchor,
      // Free space counts too, and anything inside that scrolls sideways keeps its own drag.
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: (_) => _dragged = 0,
      onHorizontalDragUpdate: (d) => _dragged += d.primaryDelta ?? 0,
      onHorizontalDragEnd: _onDragEnd,
      onHorizontalDragCancel: () => _dragged = 0,
      child: Stack(
        fit: StackFit.expand,
        children: [
          for (final (i, page) in pages.indexed)
            Offstage(
              offstage: i != _shown.index,
              child: TickerMode(
                enabled: i == _shown.index,
                // The same shape for both, so switching never rebuilds a section from scratch.
                child: AnimatedBuilder(
                  animation: i == _shown.index
                      ? _fade
                      : kAlwaysCompleteAnimation,
                  builder: (context, child) {
                    final t = i == _shown.index ? _fade.value : 1.0;
                    return Opacity(
                      opacity: t,
                      child: Transform.translate(
                        offset: Offset(_from * 24 * (1 - t), 0),
                        child: child,
                      ),
                    );
                  },
                  child: page,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
