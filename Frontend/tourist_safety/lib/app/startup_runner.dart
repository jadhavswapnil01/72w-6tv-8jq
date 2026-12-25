// lib/app/startup_runner.dart  -- FULL REPLACEMENT (adds `gate` and `delay` to steps)
import 'package:flutter/foundation.dart';

class StartupStep {
  const StartupStep(
    this.name,
    this.run, {
    this.gate,
    this.delay = Duration.zero,
  });

  final String name;
  final Future<void> Function() run;

  /// Wait for this before running (e.g. "first content is on screen").
  final Future<void> Function()? gate;

  /// Extra pause after the gate, so heavy steps do not start in the same frame.
  final Duration delay;
}

/// Runs post-first-frame startup work: steps within a lane run in order, lanes run in
/// parallel (so network work never holds up local work), and a failing or stuck step is logged
/// without stopping the rest. Runs once until [reset].
class StartupRunner {
  StartupRunner(this.lanes);

  final List<List<StartupStep>> lanes;
  Future<void>? _run;

  /// A step still at work after this long goes on by itself, and the next ones of its lane begin.
  static const _patience = Duration(seconds: 20);

  Future<void> runOnce() =>
      _run ??= Future.wait(lanes.map(_runLane)).then((_) {});

  void reset() => _run = null;

  Future<void> _runLane(List<StartupStep> lane) async {
    for (final step in lane) {
      try {
        await step.gate?.call();
        if (step.delay > Duration.zero) await Future<void>.delayed(step.delay);
      } catch (e) {
        debugPrint('[startup] ${step.name} gate failed: $e');
      }
      final watch = Stopwatch()..start();
      try {
        await step.run().timeout(_patience);
        debugPrint('[startup] ${step.name}: ${watch.elapsedMilliseconds} ms');
      } catch (e) {
        debugPrint(
          '[startup] ${step.name} failed after ${watch.elapsedMilliseconds} ms: $e',
        );
      }
    }
  }
}
