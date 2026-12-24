import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/widgets.dart';

import '../theme/tokens.dart';

/// Makes room under a page's header: it goes out of the way as somebody reads on, and comes back as soon as they scroll back.
/// Only their own finger moves it, never a list that scrolls by itself (an answer being written).
class HeaderRoom {
  HeaderRoom(TickerProvider vsync, {required this.height}) : _gone = AnimationController(vsync: vsync, duration: AppMotion.medium);

  /// How much of the header goes.
  final double height;

  final AnimationController _gone;
  ScrollDirection _way = ScrollDirection.idle;

  /// 0: the header stands. 1: it is out of the way.
  Animation<double> get gone => _gone;

  void show() {
    if (_gone.value > 0 && _gone.status != AnimationStatus.reverse) _gone.animateBack(0, curve: AppMotion.standard);
  }

  /// For a [NotificationListener] around the page.
  bool heard(ScrollNotification n) {
    final list = n.metrics;
    // The page's own list only: no row of cards in it, no lines of a text field. A screen reader finds the header where it was.
    if (n.depth != 0 ||
        list.axis != Axis.vertical ||
        n.context?.findAncestorWidgetOfExactType<EditableText>() != null ||
        WidgetsBinding.instance.platformDispatcher.accessibilityFeatures.accessibleNavigation) {
      return false;
    }
    switch (n) {
      case UserScrollNotification(:final direction):
        _way = direction;
        if (direction == ScrollDirection.idle) _settle(list);
      case ScrollUpdateNotification(:final scrollDelta?) when _way != ScrollDirection.idle:
        if (list.pixels <= list.minScrollExtent) {
          show();
        } else if (!list.outOfRange) {
          _gone.value += scrollDelta / height;
        }
      default:
    }
    return false;
  }

  /// Never half of it: whole, or away. At the beginning of the list it stands.
  void _settle(ScrollMetrics list) {
    if (_gone.value == 0) return;
    if (_gone.value < 0.5 || list.pixels < list.minScrollExtent + height) return show();
    if (_gone.value < 1) _gone.animateTo(1, curve: AppMotion.standard);
  }

  void dispose() => _gone.dispose();
}

/// The [HeaderRoom] of the page below.
class HeaderRoomScope extends InheritedWidget {
  const HeaderRoomScope({super.key, required this.room, required super.child});

  final HeaderRoom room;

  /// Null where the header always stands.
  static HeaderRoom? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<HeaderRoomScope>()?.room;

  @override
  bool updateShouldNotify(HeaderRoomScope old) => old.room != room;
}
