import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/app/startup_runner.dart';

void main() {
  group('StartupRunner', () {
    test('runs each lane in order, isolates failures, lanes run in parallel', () async {
      final log = <String>[];
      final gate = Completer<void>();
      final runner = StartupRunner([
        [
          StartupStep('a1', () async => log.add('a1')),
          StartupStep('a2', () async => throw StateError('boom')),
          StartupStep('a3', () async => log.add('a3')),
        ],
        [
          StartupStep('b1', () async {
            await gate.future;
            log.add('b1');
          }),
        ],
      ]);
      final done = runner.runOnce();
      await pumpEventQueue();
      expect(log, ['a1', 'a3']); // lane B is still blocked; lane A finished despite a2 failing
      gate.complete();
      await done;
      expect(log, ['a1', 'a3', 'b1']);
    });

    test('runs once until reset', () async {
      var runs = 0;
      final runner = StartupRunner([
        [StartupStep('x', () async => runs++)],
      ]);
      await runner.runOnce();
      await runner.runOnce();
      expect(runs, 1);
      runner.reset();
      await runner.runOnce();
      expect(runs, 2);
    });
  });
}
