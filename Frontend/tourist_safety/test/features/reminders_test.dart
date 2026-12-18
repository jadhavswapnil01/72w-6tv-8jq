import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/reminders/place_reminders.dart';

void main() {
  test('reach maps radius back to the nearest choice', () {
    expect(ReminderReach.of(200), ReminderReach.place);
    expect(ReminderReach.of(900), ReminderReach.area);
    expect(ReminderReach.of(6000), ReminderReach.city);
  });

  test('a reminder survives the trip to the native side and back', () {
    final r = PlaceReminder.create(
      note: ' Buy tea ',
      place: 'Coonoor',
      lat: 11.35,
      lon: 76.79,
      radiusM: 6000,
      alarm: true,
    );
    final back = PlaceReminder.fromJson(r.toJson());
    expect(back.note, 'Buy tea');
    expect(back.reach, ReminderReach.city);
    expect(back.alarm, isTrue);
    expect(back.repeat, isFalse);
    expect(back.id, r.id);
  });
}
