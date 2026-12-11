/// When a chat screen should bring the keyboard up by itself: when the user is likely to type.
///
/// Coming to the chat opens it. If the user closed it, it stays closed when they come back soon
/// (they were reading); after [freshAfter] it is a new visit again. Leaving while typing, or
/// with an unfinished message, brings it back. Never while an answer is coming in.
class KeyboardIntent {
  KeyboardIntent({DateTime Function()? now, this.freshAfter = const Duration(minutes: 5)})
      : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  final Duration freshAfter;

  /// Whether the keyboard was open the last time the user decided (opened, closed, or left).
  bool _lastOpen = true;
  DateTime? _at;

  bool openOnArrival({required bool hasDraft, required bool answering}) {
    if (answering) return false;
    if (hasDraft) return true;
    final at = _at;
    if (at == null || _now().difference(at) >= freshAfter) return true;
    return _lastOpen;
  }

  /// The user put the keyboard away (back button, dragging the messages).
  void closedByUser() => _mark(false);

  /// The user brought the keyboard up (tapped the input).
  void openedByUser() => _mark(true);

  /// The user left the chat (another tab or screen, or the app went to the background).
  void left({required bool keyboardOpen}) => _mark(keyboardOpen);

  void _mark(bool open) {
    _lastOpen = open;
    _at = _now();
  }
}
