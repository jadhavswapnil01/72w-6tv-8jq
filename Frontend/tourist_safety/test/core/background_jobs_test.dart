import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tourist_safety/core/jobs/background_jobs.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a saved job comes back with what the screen needs', () async {
    await BackgroundJobs.instance.save('trip_import', 'abc', extra: {
      'text': 'Day 1 Ooty',
      'inputs': [
        {'path': '/tmp/a.jpg', 'name': 'a.jpg'},
      ],
    });
    final j = await BackgroundJobs.instance.load('trip_import');
    expect(j?.job, 'abc');
    expect(j?.extra['text'], 'Day 1 Ooty');
    expect((j?.extra['inputs'] as List).length, 1);
    expect(await BackgroundJobs.instance.load('medical'), isNull);
  });

  test('a cleared or day-old job is gone', () async {
    await BackgroundJobs.instance.save('trip_import', 'abc');
    await BackgroundJobs.instance.clear('trip_import');
    expect(await BackgroundJobs.instance.load('trip_import'), isNull);

    final old = DateTime.now().subtract(const Duration(hours: 30)).millisecondsSinceEpoch;
    SharedPreferences.setMockInitialValues({'bg_job_trip_import': '{"job":"x","at":$old}'});
    expect(await BackgroundJobs.instance.load('trip_import'), isNull);
  });

  test('a broken record does not throw', () async {
    SharedPreferences.setMockInitialValues({'bg_job_trip_import': 'not json'});
    expect(await BackgroundJobs.instance.load('trip_import'), isNull);
  });
}
