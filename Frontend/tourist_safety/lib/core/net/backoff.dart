import 'dart:math' as math;

/// Exponential backoff with jitter: about 2 s, 4 s, 8 s ... capped at 60 s, each delay
/// spread by +/- [jitter] so many phones do not reconnect to the server in lockstep.
class Backoff {
  Backoff({
    this.initial = const Duration(seconds: 2),
    this.max = const Duration(seconds: 60),
    this.factor = 2,
    this.jitter = 0.2,
    math.Random? random,
  }) : _random = random ?? math.Random();

  final Duration initial;
  final Duration max;
  final double factor;
  final double jitter;
  final math.Random _random;
  int _attempt = 0;

  /// How many delays have been handed out since the last [reset].
  int get attempt => _attempt;

  Duration next() {
    final maxMs = max.inMilliseconds;
    final grown = initial.inMilliseconds * math.pow(factor, math.min(_attempt, 30));
    final base = math.min(maxMs.toDouble(), grown.toDouble());
    _attempt++;
    final spread = jitter == 0 ? 1.0 : 1 + jitter * (2 * _random.nextDouble() - 1);
    return Duration(milliseconds: (base * spread).round().clamp(1, maxMs));
  }

  void reset() => _attempt = 0;
}
