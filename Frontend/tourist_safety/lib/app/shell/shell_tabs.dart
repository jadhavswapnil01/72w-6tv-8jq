/// The four tabs of the main shell, in bar order (SOS sits between Chat and Groups).
abstract final class ShellTabs {
  static const int home = 0;
  static const int chat = 1;
  static const int groups = 2;
  static const int map = 3;
  static const int count = 4;

  /// Horizontal swipes change tabs everywhere except on the map, where they pan the map, and in
  /// Chat, which pages between Saarthi and Messages (swiping past Saarthi still goes back).
  static bool swipeEnabledOn(int index) => index != map && index != chat;
}
