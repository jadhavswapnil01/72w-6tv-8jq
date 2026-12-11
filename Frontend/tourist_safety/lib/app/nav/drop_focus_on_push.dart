import 'package:flutter/widgets.dart';

/// Opening a screen over a text field lets go of the field. Otherwise Flutter gives it its focus
/// back when that screen closes, and the keyboard comes up uninvited. A screen that wants the
/// keyboard back (an unfinished message) asks for it itself. Dialogs and sheets keep the usual
/// behaviour: the field gets its focus back when they close.
class DropFocusOnPush extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is! PageRoute || previousRoute == null) return;
    final focus = FocusManager.instance.primaryFocus;
    if (focus?.context?.findAncestorStateOfType<EditableTextState>() != null)
      focus!.unfocus();
  }
}
