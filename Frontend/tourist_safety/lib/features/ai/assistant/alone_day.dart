// lib/features/ai/assistant/alone_day.dart
//
// "Where do we go tomorrow", "Sunday ka plan": what one day of their plan holds, told without a model. Null where they ask something else.
import '../../trips/trip_plan.dart';
import '../../trips/trip_towns.dart';

final _asksForDay = RegExp(
  r"\bwhere (?:are|do|will|should|shall|did) (?:we|i) (?:go|going|be|head|heading|off)\b|\bwhere (?:to )?(?:today|tomorrow)\b|"
  r"\bwhat(?:'?s| is| are| do| have)?\b.{0,24}\b(?:plan(?:ned)?|schedule\w*|program\w*|agenda|doing|going on|happening|on|up)\b|"
  r"\bwhat (?:do|will|shall) (?:we|i) do\b|\b(?:plan|program\w*|schedule|agenda) (?:of|for|on)\b|\w'?s? (?:plan|program\w*|schedule|agenda)\W*$|"
  r"\b(?:kahan?|kidhar|kuthe) (?:jaa?na|jaa?y?en?ge|jaa? rah\w+|jaycha|jayche|jaayche|ghoomna|ghumna)\b|"
  r"\bkya (?:kya )?(?:karna|dekhna|plan|program\w*|hai|he|h)\b|\bk[ay]+y? (?:karaych[ae]|plan|aahe|ahe)\b|\b(?:ka|ki|cha|chi) (?:kya )?(?:plan|program\w*|schedule)\b|"
  r"(?:कहाँ|कहां|कुठे)\s+(?:जाना|जाएंगे|जाएँगे|जायच|घूमना)|(?:क्या|काय)\s+(?:करना|देखना|प्लान|प्लॅन|है|करायच|आहे)|(?:का|की|चा)\s+(?:क्या\s+)?(?:प्लान|प्लॅन|प्रोग्राम|कार्यक्रम)",
  caseSensitive: false,
);

/// What has been ("kal" is yesterday as well), and what is about something else on that day.
final _notThePlan = RegExp(
  r"\b(?:yesterday|did|was|were|went|gaye|gaya|gayi|the|tha|thi|kiya|weather|rain\w*|mausam|barish|baarish|temperature|open|closed?|khula|band|holiday|festival|crowd\w*|bheed|"
  r"price|cost|rates?|bhav|dollar|ticket|news|match|score)\b.*$|मौसम|बारिश|पाऊस|खुला|बंद|गए थे|गये थे|छुट्टी|त्योहार|किया",
  caseSensitive: false,
);
final _englishThe = RegExp(r"\bthe\b(?! *\W*$)", caseSensitive: false);

const _weekdays = {
  'monday': 1, 'mon': 1, 'somvar': 1, 'somwar': 1, 'सोमवार': 1, 'tuesday': 2, 'tue': 2, 'mangalvar': 2, 'mangalwar': 2, 'मंगलवार': 2, 'मंगळवार': 2, //
  'wednesday': 3, 'wed': 3, 'budhvar': 3, 'budhwar': 3, 'बुधवार': 3, 'thursday': 4, 'thu': 4, 'guruvar': 4, 'guruwar': 4, 'गुरुवार': 4, 'friday': 5, 'fri': 5, //
  'shukravar': 5, 'shukrawar': 5, 'शुक्रवार': 5, 'saturday': 6, 'sat': 6, 'shanivar': 6, 'shaniwar': 6, 'शनिवार': 6, 'sunday': 7, 'sun': 7, 'ravivar': 7, 'raviwar': 7, //
  'itwar': 7, 'रविवार': 7,
};
const _months = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];
final _date = RegExp(
  '\\b(\\d{1,2})(?:st|nd|rd|th)?(?: of)? (${_months.join('|')})[a-z]*\\b|\\b(${_months.join('|')})[a-z]* (\\d{1,2})(?:st|nd|rd|th)?\\b',
  caseSensitive: false,
);
final _dayAfter = RegExp(r'\b(?:day after tomorrow|parso\w*|parwa)\b|परसों|परवा', caseSensitive: false);
final _tomorrow = RegExp(r'\b(?:tomorrow|kal|udya\w*)\b|कल|उद्या', caseSensitive: false);
final _today = RegExp(r'\b(?:today|tonight|aaj\w*)\b|आज', caseSensitive: false);

/// The day whose plan they ask for.
DateTime? dayAsked(String said, DateTime now) {
  if (!_asksForDay.hasMatch(said) || _notThePlan.hasMatch(said.replaceAll(_englishThe, ''))) return null;
  DateTime on(int days) => DateTime(now.year, now.month, now.day + days);
  if (_dayAfter.hasMatch(said)) return on(2);
  if (_tomorrow.hasMatch(said)) return on(1);
  if (_today.hasMatch(said)) return on(0);
  if (_date.firstMatch(said) case final m?) {
    final day = int.parse(m[1] ?? m[4]!), month = _months.indexOf((m[2] ?? m[3]!).toLowerCase()) + 1;
    final d = DateTime(now.year, month, day);
    if (d.month != month) return null;
    return daysBetween(now, d) < -180 ? DateTime(now.year + 1, month, day) : d;
  }
  for (final w in said.toLowerCase().split(RegExp(r'[^\p{L}\p{M}]+', unicode: true))) {
    if (_weekdays[w] case final n?) return on((n - now.weekday) % 7);
  }
  return null;
}

String _by(String language, String en, String hi, String hinglish) => switch (language) {
  'hi' => hi,
  'hi-Latn' => hinglish,
  _ => en,
};

/// They want an idea, not only what is written down.
final wantsIdea = RegExp(r"\b(?:should|could|can|suggest\w*|recommend\w*|chahiye|sakt[aei]|best)\b|चाहिए|सकत|सुझा", caseSensitive: false);

/// What [day] of the plan holds: by the clock, then what can be done at any time, then the bed. [free]: nothing is planned.
({String text, bool free}) dayTold(TripPlan plan, DateTime day, DateTime now, String language) {
  final today = DateTime(now.year, now.month, now.day), off = daysBetween(today, day);
  final date = switch (off) {
    0 => _by(language, 'Today, ${dayText(day)}', 'आज, ${dayText(day)}', 'Aaj, ${dayText(day)}'),
    1 => _by(language, 'Tomorrow, ${dayText(day)}', 'कल, ${dayText(day)}', 'Kal, ${dayText(day)}'),
    _ => dayText(day),
  };
  final under = <TripItem>[], timed = <TripItem>[], loose = <TripItem>[];
  TripItem? bed;
  for (final i in plan.items) {
    final from = tripDay(i.start);
    if (from == null || i.isTown || i.status == 'cancelled' || (i.mark != null && i.mark != TripMark.done)) continue;
    if (i.kind == ItemKind.stay) {
      final to = tripDay(i.end) ?? from;
      if (!from.isAfter(day) && (to.isAfter(day) || from == day)) bed = i;
      continue;
    }
    final clock = hasClock(i.start), to = tripDay(i.end) ?? from;
    if (from.isAfter(day) || to.isBefore(day)) continue;
    if (off == 0 && (i.mark == TripMark.done || clock && (tripTime(i.end) ?? tripTime(i.start)!).isBefore(now))) continue;
    if (from == day) {
      (clock ? timed : loose).add(i);
    } else if (!clock) {
      loose.add(i); // a sight for any of these days
    } else if (i.kind == ItemKind.travel) {
      under.add(i); // the night train that arrives in the morning
    }
  }
  timed.sort((a, b) => a.start!.compareTo(b.start!));
  var towns = townsWords(townsOn(plan, day));
  if (towns == bed?.label) towns = null;
  if (under.isEmpty && timed.isEmpty && loose.isEmpty) {
    final free = _by(language, 'Nothing more is planned.', 'और कुछ तय नहीं है।', 'Aur kuch tay nahi hai.');
    final text = [
      '**$date**${towns == null ? '' : ': $towns'}',
      '',
      off == 0 ? free : _by(language, 'Nothing is planned yet.', 'अभी कुछ तय नहीं है।', 'Abhi kuch tay nahi hai.'),
      if (bed != null) '\n- ${_by(language, 'Stay', 'ठहरना', 'Rukna')}: ${bed.label}',
    ].join('\n');
    return (text: text, free: true);
  }
  final more = timed.length - 9;
  final text = [
    '**$date**${towns == null ? '' : ': $towns'}',
    '',
    for (final i in under)
      if (hasClock(i.end) && tripDay(i.end) == day)
        '- ${_by(language, 'Until ${clockText(i.end)}', '${clockText(i.end)} तक', '${clockText(i.end)} tak')}: ${i.label}'
      else
        '- ${_by(language, 'All day', 'पूरा दिन', 'Poora din')}: ${i.label}',
    for (final i in timed.take(9)) '- ${clockText(i.start)}: ${i.label}',
    if (more > 0) '- ${_by(language, 'and $more more', 'और $more', 'aur $more')}',
    if (loose.isNotEmpty)
      '- ${_by(language, 'Any time', 'किसी भी समय', 'Kabhi bhi')}: ${loose.take(6).map((i) => i.label).join(', ')}${loose.length > 6 ? ' +${loose.length - 6}' : ''}',
    if (bed != null) '- ${_by(language, 'Stay', 'ठहरना', 'Rukna')}: ${bed.label}',
  ].join('\n');
  return (text: text, free: false);
}
