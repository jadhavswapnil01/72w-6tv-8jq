/// Spec §5.1 outbox rule: two failed internet sends within 20 s mean the server is unusable for
/// chat for 60 s, so messages go to phones nearby instead of waiting on a link that keeps failing.
/// A weak signal alone never blocks; only real failures do. Any success clears the guard.
class OutboxNetGuard {
  OutboxNetGuard({DateTime Function()? now}) : _now = now ?? DateTime.now;

  static const failWindow = Duration(seconds: 20);
  static const blockFor = Duration(seconds: 60);

  final DateTime Function() _now;
  final List<DateTime> _failures = [];
  DateTime? _blockedUntil;

  void failed() {
    final t = _now();
    _failures
      ..removeWhere((f) => t.difference(f) > failWindow)
      ..add(t);
    if (_failures.length >= 2) {
      _blockedUntil = t.add(blockFor);
      _failures.clear();
    }
  }

  void succeeded() {
    _failures.clear();
    _blockedUntil = null;
  }

  bool get blocked {
    final until = _blockedUntil;
    return until != null && _now().isBefore(until);
  }
}
