import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tourist_safety/features/reminders/did_reminders.dart';
import 'package:tourist_safety/features/reminders/place_reminders.dart';
import 'package:tourist_safety/features/reminders/time_reminders.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final did = DidReminders.instance;
  final kept = <String, Map<String, dynamic>>{};
  final scheduled = <String>[];

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    kept.clear();
    scheduled.clear();
    did.forget();
    TimeReminders.instance
      ..schedule = ((r) async => scheduled.add(r.note))
      ..cancel = (id) async {};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('saarthi_core/reminders'),
      (call) async {
        switch (call.method) {
          case 'put':
            final r = jsonDecode(call.arguments as String) as Map<String, dynamic>;
            kept['${r['id']}'] = r;
            return true;
          case 'remove':
            kept.remove(call.arguments);
          case 'status':
            return jsonEncode({'reminders': kept.values.toList(), 'permitted': true});
        }
        return null;
      },
    );
  });

  Map<String, Object?> tea([String uid = 'a1']) => {
    'type': 'did', 'kind': 'place_reminder', 'uid': uid, 'note': 'Buy tea', //
    'place': 'Coonoor', 'lat': 11.353, 'lng': 76.7959, 'reach': 'city',
  };

  test('a did block creates one reminder, twice delivered still one', () async {
    await Future.wait([did.carryOut(tea()), did.carryOut(tea())]);
    did.forget(); // the app was closed in between
    await did.carryOut(tea());
    await did.carryOut(tea('b2')); // the same thing asked again
    expect(kept.length, 1);
    expect(kept.values.single['radius_m'], ReminderReach.city.radiusM);
  });

  test('undo removes it, and it does not come back by itself', () async {
    await did.carryOut(tea());
    await did.undo(tea());
    expect(kept, isEmpty);
    await did.carryOut(tea());
    expect(kept, isEmpty);
    await did.carryOut(tea(), again: true);
    expect(kept.length, 1);
  });

  test('a time in the past is not said to be set', () async {
    Map<String, Object?> at(String uid, DateTime t) =>
        {'type': 'did', 'kind': 'reminder', 'uid': uid, 'note': 'Leave', 'at': t.toUtc().toIso8601String()};
    await did.carryOut(at('t1', DateTime.now().subtract(const Duration(minutes: 5))));
    expect(did.failed.value['t1'], 'That time has passed.');
    await did.carryOut(at('t2', DateTime.now().add(const Duration(hours: 2))));
    expect(scheduled, ['Leave']);
    expect(TimeReminders.instance.state.value.single.note, 'Leave');
  });
}
