import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tourist_safety/core/location/exact_fix.dart';
import 'package:tourist_safety/core/location/location_service.dart';

void main() {
  LocationFix fix(double accuracy, {Duration ago = Duration.zero, double north = 0}) => LocationFix(
    lat: 11.41 + north / 111195,
    lon: 76.7,
    accuracyM: accuracy,
    at: DateTime.now().subtract(ago),
  );

  /// Readings after so many milliseconds each; the phone keeps measuring until nobody listens.
  FixSource phone(List<(int, double)> readings, {void Function()? onStop}) => () {
    late StreamController<LocationFix> out;
    final timers = <Timer>[];
    out = StreamController(
      onListen: () {
        for (final (ms, accuracy) in readings) {
          timers.add(Timer(Duration(milliseconds: ms), () => out.add(fix(accuracy))));
        }
      },
      onCancel: () {
        for (final t in timers) {
          t.cancel();
        }
        onStop?.call();
      },
    );
    return out.stream;
  };

  Future<List<ExactProgress>> run(FixSource source, {int limit = 400, int settle = 100}) => exactFix(
    source,
    limit: Duration(milliseconds: limit),
    settle: Duration(milliseconds: settle),
  ).toList();

  test('keeps the best of 80, 35, 60, 14 m and stops at 14', () async {
    var stopped = false;
    final seen = await run(phone([(5, 80), (10, 35), (15, 60), (20, 14), (300, 5)], onStop: () => stopped = true));
    expect([for (final p in seen) p.best.accuracyM], [80, 35, 14]);
    expect([for (final p in seen) p.done], [false, false, true]);
    expect(stopped, isTrue, reason: 'the GPS is switched off again');
  });

  test('stops once a good reading no longer improves, and returns it', () async {
    final watch = Stopwatch()..start();
    final seen = await run(phone([(5, 40), (10, 28), (60, 33)]), limit: 5000);
    expect(seen.last.best.accuracyM, 28);
    expect(seen.last.done, isTrue);
    expect(watch.elapsedMilliseconds, lessThan(1500));
  });

  test('a rough first reading is not enough to stop: it listens until the limit', () async {
    final seen = await run(phone([(5, 900), (250, 40)]), limit: 400);
    expect(seen.last.best.accuracyM, 40);
    expect(seen.last.done, isTrue);
  });

  test('nothing heard: ends without a position', () async {
    expect(await run(phone([]), limit: 50), isEmpty);
  });

  testWidgets('every exact fix is handed to the guardian and shown while it gets better', (t) async {
    SharedPreferences.setMockInitialValues({});
    final messenger = t.binding.defaultBinaryMessenger;
    const geolocator = MethodChannel('flutter.baseflow.com/geolocator');
    const guardian = MethodChannel('saarthi_core/location');
    messenger.setMockMethodCallHandler(
      geolocator,
      (call) async => switch (call.method) {
        'isLocationServiceEnabled' => true,
        'checkPermission' => 3, // always allowed
        'getLocationAccuracy' => 1, // precise
        _ => null,
      },
    );
    final handed = <MethodCall>[];
    messenger.setMockMethodCallHandler(guardian, (call) async {
      handed.add(call);
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(geolocator, null);
      messenger.setMockMethodCallHandler(guardian, null);
    });

    final svc = LocationService.instance..gpsReadings = phone([(20, 35), (40, 9)]);
    final words = <String>[];
    svc.finding.addListener(() {
      if (svc.finding.value != null) words.add(svc.finding.value!.words);
    });
    final got = await t.runAsync(() => svc.precise(refreshScore: true));
    expect(got!.accuracyM, 9);
    expect(words, containsAllInOrder(['Looking for satellites', '35 m, getting better']));
    expect(svc.finding.value, isNull);
    final call = handed.singleWhere((c) => c.method == 'injectFix');
    expect(call.arguments, containsPair('accuracyM', 9.0));
    expect(call.arguments, containsPair('refresh', true));
    expect(svc.lastFix.value!.accuracyM, 9);
  });

  group('which position is kept', () {
    test('a rough one does not replace an exact one a minute later', () {
      final kept = LocationFix.best(fix(800, north: 300), fix(12, ago: const Duration(minutes: 1)));
      expect(kept.lat, closeTo(11.41, 1e-9));
      expect(kept.accuracyM, closeTo(102, 1), reason: '12 m and a minute of walking');
      expect(kept.age.inSeconds, 0);
    });

    test('a better one, a far one and a late one do', () {
      final old = fix(12, ago: const Duration(minutes: 1));
      expect(LocationFix.best(fix(8), old).accuracyM, 8);
      expect(LocationFix.best(fix(800, north: 5000), old).accuracyM, 800, reason: 'five kilometres on');
      expect(LocationFix.best(fix(800, north: 300), fix(12, ago: const Duration(minutes: 20))).accuracyM, 800);
    });
  });
}
