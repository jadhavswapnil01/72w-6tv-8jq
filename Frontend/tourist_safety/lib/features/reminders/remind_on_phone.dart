// lib/features/reminders/remind_on_phone.dart
//
// "Remind me tomorrow 4 pm" without internet: the phone reads the time itself and sets it, with the same card and Undo as the server's.
// It needs no offline model; with one it is also there at once instead of after half a minute.
import 'did_reminders.dart';
import 'time_reminders.dart' show reminderWords;
import 'when_said.dart';

/// Marks a card that was made on the phone, so that it stays under an answer that did not come from the server.
const madeHere = 'here';

typedef OnPhone = ({String text, Map<String, Object?>? card});

String reminderSet(String language) => switch (language) {
  'hi' => 'रिमाइंडर लग गया। यह बिना इंटरनेट के भी बजेगा।',
  'hi-Latn' => 'Reminder lag gaya. Yeh bina internet ke bhi bajega.',
  _ => 'Your reminder is set. It rings without internet too.',
};

/// Null when [said] asks for no reminder, or when its time cannot be read for sure.
Future<OnPhone?> remindOnPhone(String said, {String language = 'en', DateTime? clock}) async {
  if (!wantsReminder(said)) return null;
  final now = clock ?? DateTime.now(), when = whenSaid(said, now);
  if (when == null) return null;
  final (passed, guessed, failed) = switch (language) {
    'hi' => ('वह समय निकल चुका है। कोई आगे का समय बताएं।', 'आपने समय नहीं बताया, इसे बदलने के लिए कार्ड पर टैप करें।', 'यह रिमाइंडर नहीं लग पाया।'),
    'hi-Latn' => (
      'Woh time nikal chuka hai. Koi aage ka time bataiye.',
      'Aapne time nahi bataya, badalne ke liye card par tap kijiye.',
      'Yeh reminder nahi lag paya.',
    ),
    _ => (
      'That time has passed. Name one that is still to come.',
      'You named no hour: tap the card to change it.',
      'This reminder could not be set.',
    ),
  };
  final set = reminderSet(language);
  if (!when.at.isAfter(now)) return (text: passed, card: null);
  final note = reminderNote(when.rest), id = 'phone-${now.microsecondsSinceEpoch}';
  final card = <String, Object?>{
    'type': 'did',
    'v': 1,
    'id': id,
    'uid': id,
    'kind': 'reminder',
    'title': 'Reminder set',
    'note': note.isEmpty ? 'Reminder' : note,
    'at': when.at.toIso8601String(),
    'fallback': 'Reminder: ${note.isEmpty ? '' : '$note, '}${reminderWords(when.at, now)}',
    madeHere: true,
  };
  await DidReminders.instance.carryOut(card);
  // The card says why and leads to the Reminders page.
  if (!DidReminders.instance.ids.value.containsKey(id)) return (text: failed, card: card);
  return (text: when.timed ? set : '$set $guessed', card: card);
}

/// When there is no server, no offline model, and the time was not one the phone can read by itself.
String? remindHint(String said) => wantsReminder(said)
    ? 'I can set a reminder on this phone when you name the time, like "in 20 minutes" or "tomorrow 4 pm". '
          'For one at a place, tap "Remind me" on Home.'
    : null;
