import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../../app/shell/header_room.dart';
import '../../../app/theme/tokens.dart';
import '../../../app/tour/spots.dart';
import '../../../app/tour/tour.dart';
import '../../../main_screen.dart' show MainShell;
import '../../ai/assistant/assistant_screen.dart';
import 'chat_header.dart';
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

class _ChatTabState extends State<ChatTab> with TickerProviderStateMixin {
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

  /// One for both sections: whoever comes to the other one, back to the tab, or on the tour, finds the header in its place.
  late final HeaderRoom _room = HeaderRoom(this, height: ChatHeader.row);

  @override
  void initState() {
    super.initState();
    ChatSections.current.addListener(_follow);
    MainShell.currentTab.addListener(_room.show);
    Tour.showing.addListener(_room.show);
  }

  @override
  void dispose() {
    ChatSections.current.removeListener(_follow);
    MainShell.currentTab.removeListener(_room.show);
    Tour.showing.removeListener(_room.show);
    _room.dispose();
    _enter.dispose();
    super.dispose();
  }

  void _follow() {
    final to = ChatSections.current.value;
    if (to == _shown) return;
    _room.show();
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

  /// The tour's finger swipes, and the page goes along.
  Future<void> _swipeForTour(TourStage tour) async {
    if (await tour.finger(TourHand.swipe)) _select(ChatSection.messages);
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      widget.saarthi ?? const AssistantScreen(),
      widget.messages ?? const ConversationsScreen(),
    ];
    return HeaderRoomScope(
      room: _room,
      child: GestureDetector(
        // Free space counts too, and anything inside that scrolls sideways keeps its own drag.
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart: (_) => _dragged = 0,
        onHorizontalDragUpdate: (d) => _dragged += d.primaryDelta ?? 0,
        onHorizontalDragEnd: _onDragEnd,
        onHorizontalDragCancel: () => _dragged = 0,
        child: _sections(pages),
      ),
    );
  }

  Widget _sections(List<Widget> pages) => Stack(
    fit: StackFit.expand,
    children: [
      for (final (i, page) in pages.indexed)
        Offstage(
          offstage: i != _shown.index,
          child: TickerMode(
            enabled: i == _shown.index,
            // The same shape for both, so switching never rebuilds a section from scratch.
            child: AnimatedBuilder(
              animation: i == _shown.index ? _fade : kAlwaysCompleteAnimation,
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
              child: NotificationListener<ScrollNotification>(
                onNotification: _room.heard,
                child: page,
              ),
            ),
          ),
        ),
      // The page between its bars: what the tour lights to show the swipe.
      Positioned.fill(
        top: ChatHeader.heightOf(context),
        bottom: AppBars.bottomSpace(MediaQuery.paddingOf(context)),
        child: IgnorePointer(
          child: TourSpot(
            Spots.chatPage,
            show: _swipeForTour,
            child: const SizedBox.expand(),
          ),
        ),
      ),
    ],
  );
}
