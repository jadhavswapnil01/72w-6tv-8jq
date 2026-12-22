import 'dart:async';

import 'package:flutter/foundation.dart';

import 'location_service.dart';

/// Where readings come from: the phone's GPS in the app, a list in tests. Measuring stops when nobody listens.
typedef FixSource = Stream<LocationFix> Function();

@immutable
class ExactProgress {
  const ExactProgress(this.best, {this.done = false});

  /// The best reading so far.
  final LocationFix best;
  final bool done;
}

/// Good enough to stop early when readings no longer improve; anything rougher waits for the satellites.
const double _usableM = 50;

/// Listens to the GPS and keeps the best reading, not the first: the first ones are often a guess from Wi-Fi.
/// Tells every improvement and ends at [goodM], when a usable reading has not improved for [settle], or at [limit].
/// Ends without a value when nothing was heard.
Stream<ExactProgress> exactFix(
  FixSource source, {
  Duration limit = const Duration(seconds: 20),
  double goodM = 15,
  Duration settle = const Duration(seconds: 5),
}) {
  late final StreamController<ExactProgress> out;
  StreamSubscription<LocationFix>? readings;
  Timer? limitTimer, settleTimer;
  LocationFix? best;

  Future<void> stop() async {
    limitTimer?.cancel();
    settleTimer?.cancel();
    final r = readings;
    readings = null;
    await r?.cancel();
  }

  Future<void> finish() async {
    if (out.isClosed) return;
    final b = best;
    if (b != null) out.add(ExactProgress(b, done: true));
    final closed = out.close();
    await stop();
    await closed;
  }

  void heard(LocationFix fix) {
    if (out.isClosed) return;
    final now = DateTime.now();
    final old = best;
    // A reading the phone had lying around counts with the time that has passed since.
    if (old != null && fix.uncertaintyM(now) >= old.uncertaintyM(now)) return;
    best = fix;
    final doubt = fix.uncertaintyM(now);
    if (doubt <= goodM) {
      unawaited(finish());
      return;
    }
    out.add(ExactProgress(fix));
    settleTimer?.cancel();
    if (doubt <= _usableM) settleTimer = Timer(settle, finish);
  }

  out = StreamController(
    onListen: () {
      limitTimer = Timer(limit, finish);
      readings = source().listen(
        heard,
        onError: (Object e) {
          debugPrint('[loc] reading failed: $e');
          unawaited(finish());
        },
        onDone: finish,
      );
    },
    onCancel: stop,
  );
  return out.stream;
}
