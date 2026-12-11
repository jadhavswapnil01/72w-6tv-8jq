import 'package:flutter/foundation.dart';
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:saarthi_core/saarthi_core.dart';

/// Events from the native core (status, score, estimate, log), broadcast.
final coreEventsProvider = Provider<Stream<CoreEvent>>((ref) => SaarthiCore.events);

/// The guardian: on or off, running, and what stops it (location off, signed out, ...).
final guardianStatusProvider = StreamProvider<GuardianStatus>(
  (ref) => seededStream(
    SaarthiCore.getStatus,
    ref
        .watch(coreEventsProvider)
        .where((e) => e.type == CoreEventType.status && e.status != null)
        .map((e) => e.status!),
  ),
);

/// The latest safety score (from the server or an offline estimate), kept by the native
/// core; null before the first one and after the user changes.
final safetyScoreProvider = StreamProvider<SafetyScoreSnapshot?>(
  (ref) => seededStream(
    SaarthiCore.getScore,
    ref.watch(coreEventsProvider).where((e) => e.type == CoreEventType.score).map((e) {
      // Only a user change or sign-out clears it (Task 12); anything else here is a bug to chase.
      if (e.score == null) debugPrint('[guardian] score cleared by the core');
      return e.score;
    }),
  ),
);

/// [seed]'s value, then every value from [updates]. Listens to [updates] before asking for
/// the seed, so nothing in between is lost; a seed that arrives after an update is older
/// than it and is dropped.
Stream<T> seededStream<T>(Future<T> Function() seed, Stream<T> updates) {
  StreamSubscription<T>? subscription;
  var updated = false;
  late final StreamController<T> controller;
  controller = StreamController<T>(
    onListen: () {
      subscription = updates.listen(
        (value) {
          updated = true;
          controller.add(value);
        },
        // Once something showed, a hiccup keeps it on screen: the score never blanks out (Task 12).
        onError: (Object error, StackTrace stack) {
          if (updated) {
            debugPrint('[guardian] score error kept last: $error');
            return;
          }
          controller.addError(error, stack);
        },
      );
      seed().then(
        (value) {
          if (!updated) {
            updated = true;
            controller.add(value);
          }
        },
        onError: (Object error, StackTrace stack) {
          if (!updated) controller.addError(error, stack);
        },
      );
    },
    onCancel: () => subscription?.cancel(),
  );
  return controller.stream;
}
