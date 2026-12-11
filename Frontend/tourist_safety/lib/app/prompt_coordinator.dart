// lib/app/prompt_coordinator.dart  -- NEW FILE
//
// ONE queue for everything that interrupts the user: the protection-setup page, permission
// rationale sheets, the "answer without internet?" offer, the feature tours. Rules:
//   * one at a time (a dialog never opens over a tour or a permission dialog);
//   * content first: nothing starts until the first screen has its data ([StartupGates.firstContent]);
//   * the app must be in the foreground;
//   * a pause between prompts, then the next one by priority;
//   * safety-critical UI (group SOS dialog, SOS screen) does NOT go through here: it shows at once.
//
// Priorities: 10 protection setup, 20 offline-AI offer, 40+ tours.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// "The first screen has its data" gate. Home calls [markContentReady] after its local loads;
/// a failsafe opens it after 8 s so a deep link into another tab never blocks start-up.
class StartupGates {
  StartupGates._();

  static Completer<void> _content = Completer<void>();

  static Future<void> get firstContent =>
      _content.future.timeout(const Duration(seconds: 8), onTimeout: () {});

  static void markContentReady() {
    if (!_content.isCompleted) _content.complete();
  }

  /// Sign-out.
  static void reset() => _content = Completer<void>();
}

class PromptTask {
  PromptTask({
    required this.id,
    required this.priority,
    required this.run,
    this.ready,
    this.afterContent = true,
    this.maxWait = const Duration(minutes: 3),
    this.settle = const Duration(milliseconds: 1200),
  }) : queuedAt = DateTime.now();

  /// Unique: a task with the same id is queued / shown once per session.
  final String id;

  /// Lower runs first.
  final int priority;

  /// Shows the prompt and completes when the user is done with it.
  final Future<void> Function() run;

  /// Extra condition (e.g. "my tab is on screen"). Checked every 500 ms.
  final bool Function()? ready;

  final bool afterContent;

  /// Not ready within this long: dropped (can be queued again later, e.g. on the next visit).
  final Duration maxWait;

  /// Pause after this prompt before the next one.
  final Duration settle;

  final DateTime queuedAt;
}

class PromptCoordinator {
  PromptCoordinator._();
  static final PromptCoordinator instance = PromptCoordinator._();

  final List<PromptTask> _queue = [];
  final Set<String> _shown = {};
  bool _draining = false;

  /// The id being shown right now (null: nothing). Other code (e.g. keyboard auto-focus) can look.
  final ValueNotifier<String?> active = ValueNotifier<String?>(null);

  bool get isBusy => active.value != null || _queue.isNotEmpty;

  void enqueue(PromptTask task) {
    if (_shown.contains(task.id) ||
        _queue.any((t) => t.id == task.id) ||
        active.value == task.id)
      return;
    _queue
      ..add(task)
      ..sort((a, b) => a.priority.compareTo(b.priority));
    unawaited(_drain());
  }

  /// Lets prompts already shown this session run again (Settings > Replay the tour).
  void forget(bool Function(String id) which) => _shown.removeWhere(which);

  /// Sign-out: forget the session.
  void reset() {
    _queue.clear();
    _shown.clear();
  }

  Future<void> _drain() async {
    if (_draining) return;
    _draining = true;
    try {
      while (_queue.isNotEmpty) {
        await _waitForeground();
        if (_queue.any((t) => t.afterContent)) await StartupGates.firstContent;
        final now = DateTime.now();
        _queue.removeWhere((t) => now.difference(t.queuedAt) > t.maxWait);
        final index = _queue.indexWhere((t) => t.ready?.call() ?? true);
        if (index < 0) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
          continue;
        }
        final task = _queue.removeAt(index);
        _shown.add(task.id);
        active.value = task.id;
        try {
          await task.run();
        } catch (e) {
          debugPrint('[prompt] ${task.id} failed: $e');
        } finally {
          active.value = null;
        }
        await Future<void>.delayed(task.settle);
      }
    } finally {
      _draining = false;
    }
  }

  Future<void> _waitForeground() async {
    while (true) {
      final state = WidgetsBinding.instance.lifecycleState;
      if (state == null || state == AppLifecycleState.resumed) return;
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
  }
}

/// Lets a showcase tour take part in the queue: the task completes when the tour ends.
///
///   final _tour = TourRunner();
///   ShowCaseWidget(onFinish: _tour.finished, builder: ...)
///   run: () => _tour.run(() async { ... ShowCaseWidget.of(ctx).startShowCase(keys); })
class TourRunner {
  Completer<void>? _done;

  void finished() {
    final d = _done;
    if (d != null && !d.isCompleted) d.complete();
  }

  /// [start] must call `startShowCase` (or call [finished] when there is nothing to show).
  /// The failsafe releases the queue if the user dismisses the tour in a way that skips onFinish.
  Future<void> run(
    Future<void> Function() start, {
    Duration failsafe = const Duration(seconds: 90),
  }) async {
    _done = Completer<void>();
    await start();
    await _done!.future.timeout(failsafe, onTimeout: () {});
  }
}
