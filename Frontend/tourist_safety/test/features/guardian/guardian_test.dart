import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:saarthi_core/testing.dart';
import 'package:tourist_safety/features/guardian/guardian_providers.dart';
import 'package:tourist_safety/features/guardian/guardian_session.dart';
import 'package:tourist_safety/features/guardian/score_presentation.dart';
import 'package:tourist_safety/utils/app_colors.dart';

SafetyScoreSnapshot snap(int score, {ScoreSource source = ScoreSource.online, int updatedAtMs = 0}) =>
    SafetyScoreSnapshot(
      score: score,
      risk: 'Low risk',
      updatedAtMs: updatedAtMs,
      source: source,
      lat: 18.52,
      lon: 73.85,
      reasons: const [],
    );

GuardianStatus status({bool enabled = false, bool running = false}) =>
    GuardianStatus(enabled: enabled, running: running, scannerEnabled: true, scannerActive: false);

class FakeCore extends SaarthiCoreHostApi {
  SafetyScoreSnapshot? score;
  GuardianStatus current = status();

  @override
  Future<SafetyScoreSnapshot?> getScore() async => score;

  @override
  Future<GuardianStatus> getStatus() async => current;
}

void main() {
  group('seededStream', () {
    test('emits the seed, then every update', () async {
      final updates = StreamController<int>.broadcast();
      final values = <int>[];
      final sub = seededStream(() async => 1, updates.stream).listen(values.add);
      await pumpEventQueue();
      updates.add(2);
      await pumpEventQueue();
      expect(values, [1, 2]);
      await sub.cancel();
    });

    test('an update that arrives before the seed wins and the older seed is dropped', () async {
      final updates = StreamController<int>.broadcast();
      final seed = Completer<int>();
      final values = <int>[];
      final sub = seededStream(() => seed.future, updates.stream).listen(values.add);
      await pumpEventQueue();
      updates.add(2);
      seed.complete(1);
      await pumpEventQueue();
      expect(values, [2]);
      await sub.cancel();
    });

    test('a failing seed is reported and updates still flow', () async {
      final updates = StreamController<int>.broadcast();
      final errors = <Object>[];
      final values = <int>[];
      final sub = seededStream<int>(() async => throw StateError('no plugin'), updates.stream)
          .listen(values.add, onError: errors.add);
      await pumpEventQueue();
      updates.add(3);
      await pumpEventQueue();
      expect(errors, hasLength(1));
      expect(values, [3]);
      await sub.cancel();
    });
  });

  group('providers', () {
    late FakeCore core;
    late StreamController<CoreEvent> events;
    late ProviderContainer container;

    setUp(() {
      core = FakeCore();
      SaarthiCore.hostApi = core;
      events = StreamController<CoreEvent>.broadcast();
      container = ProviderContainer(overrides: [coreEventsProvider.overrideWithValue(events.stream)]);
    });
    tearDown(() => container.dispose());

    test('safetyScoreProvider starts from the stored score and follows score events', () async {
      core.score = snap(82);
      final seen = <int?>[];
      container.listen(safetyScoreProvider, (_, next) => seen.add(next.value?.score), fireImmediately: true);
      await pumpEventQueue();
      events.add(CoreEvent(type: CoreEventType.status, status: status(enabled: true)));
      events.add(CoreEvent(type: CoreEventType.score, score: snap(64)));
      await pumpEventQueue();
      expect(seen.whereType<int>().toList(), [82, 64]);
    });

    test('a score event without a score clears it (another user signed in)', () async {
      core.score = snap(82);
      final sub = container.listen(safetyScoreProvider, (_, _) {});
      await pumpEventQueue();
      expect(sub.read().value?.score, 82);
      events.add(CoreEvent(type: CoreEventType.score));
      await pumpEventQueue();
      expect(sub.read().hasValue, isTrue);
      expect(sub.read().value, isNull);
    });

    test('guardianStatusProvider follows status events only', () async {
      core.current = status(enabled: true, running: false);
      final sub = container.listen(guardianStatusProvider, (_, _) {});
      await pumpEventQueue();
      expect(sub.read().value?.running, isFalse);
      events.add(CoreEvent(type: CoreEventType.score, score: snap(50)));
      events.add(CoreEvent(type: CoreEventType.status, status: status(enabled: true, running: true)));
      await pumpEventQueue();
      expect(sub.read().value?.running, isTrue);
    });
  });

  group('start policy', () {
    test('the first sign-in of a user turns protection on', () {
      expect(guardianStartAction(status: status(), autoStartedFor: null, userId: 'u1'), GuardianStart.start);
    });

    test('a user who pressed Stop stays stopped', () {
      expect(guardianStartAction(status: status(), autoStartedFor: 'u1', userId: 'u1'), GuardianStart.none);
    });

    test('protection the system killed is restarted when the app opens', () {
      expect(
        guardianStartAction(status: status(enabled: true), autoStartedFor: 'u1', userId: 'u1'),
        GuardianStart.start,
      );
    });

    test('running protection is left alone', () {
      expect(
        guardianStartAction(status: status(enabled: true, running: true), autoStartedFor: 'u1', userId: 'u1'),
        GuardianStart.none,
      );
    });

    test('another user signing in gets protection turned on', () {
      expect(guardianStartAction(status: status(), autoStartedFor: 'u1', userId: 'u2'), GuardianStart.start);
    });
  });

  group('danger zones', () {
    test('cached geofences become core zones', () {
      final zones = dangerZonesFromRows([
        {'id': '7', 'latitude': 18.5, 'longitude': 73.8, 'radius': 250, 'severity_score': 0.7},
      ]);
      expect(zones, hasLength(1));
      expect(zones.single.id, '7');
      expect(zones.single.lat, 18.5);
      expect(zones.single.lon, 73.8);
      expect(zones.single.radiusM, 250.0);
      expect(zones.single.severity, 0.7);
    });

    test('rows without a real position are skipped; radius and severity are made safe', () {
      final zones = dangerZonesFromRows([
        {'id': 'a', 'latitude': null, 'longitude': 73.8, 'radius': 100, 'severity_score': 0.5},
        {'id': 'b', 'latitude': 0.0, 'longitude': 0.0, 'radius': 100, 'severity_score': 0.5},
        {'id': 'c', 'latitude': 18.5, 'longitude': 73.8, 'radius': 0, 'severity_score': 3.0},
        {'id': 'd', 'latitude': 18.5, 'longitude': 73.8, 'radius': null, 'severity_score': null},
      ]);
      expect(zones.map((z) => z.id), ['c', 'd']);
      expect(zones[0].radiusM, 100.0);
      expect(zones[0].severity, 1.0);
      expect(zones[1].radiusM, 100.0);
      expect(zones[1].severity, 0.5);
    });
  });

  group('score presentation', () {
    test('risk colours follow the policy bands', () {
      expect(riskColor(70), AppColors.success);
      expect(riskColor(69), AppColors.warning);
      expect(riskColor(50), AppColors.warning);
      expect(riskColor(49), AppColors.error);
    });

    test('the age label says how old the score is and whether it is an estimate', () {
      final now = DateTime.fromMillisecondsSinceEpoch(100 * 3600 * 1000);
      int ago(Duration d) => now.subtract(d).millisecondsSinceEpoch;
      expect(scoreAgeLabel(snap(80, updatedAtMs: ago(const Duration(seconds: 20))), now), 'Updated just now');
      expect(scoreAgeLabel(snap(80, updatedAtMs: ago(const Duration(minutes: 5))), now), 'Updated 5 min ago');
      expect(scoreAgeLabel(snap(80, updatedAtMs: ago(const Duration(hours: 2, minutes: 10))), now), 'Updated 2 h ago');
      expect(scoreAgeLabel(snap(80, updatedAtMs: ago(const Duration(days: 3))), now), 'Updated 3 days ago');
      expect(scoreAgeLabel(snap(80, updatedAtMs: ago(const Duration(days: 1, hours: 2))), now), 'Updated 1 day ago');
      expect(
        scoreAgeLabel(snap(80, source: ScoreSource.offline, updatedAtMs: ago(const Duration(minutes: 5))), now),
        'Offline estimate · 5 min ago',
      );
      expect(scoreAgeLabel(snap(80, updatedAtMs: ago(const Duration(minutes: -3))), now), 'Updated just now');
    });
  });
}
