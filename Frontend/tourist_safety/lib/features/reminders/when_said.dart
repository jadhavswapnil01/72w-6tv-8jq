// lib/features/reminders/when_said.dart
//
// The moment somebody names, read on the phone by rules: "tomorrow 4 pm", "in 20 minutes", "kal subah 7 baje", "सोमवार को शाम 6 बजे".
// It needs no internet and no model. The words for days are those the server knows (intel/plans/when.py). What cannot be read for sure
// is not guessed: then it is null, and whoever asked goes on as without it.
import 'package:flutter/foundation.dart';

@immutable
class WhenSaid {
  const WhenSaid(this.at, {required this.timed, required this.rest});

  /// On the phone's clock.
  final DateTime at;

  /// They said the hour. Without one it is the usual hour of the part of the day they named, or nine in the morning.
  final bool timed;

  /// What they said besides it.
  final String rest;
}

// ---- words ----------------------------------------------------------------------------------------------------------------------------

/// Whole words in Latin letters; in the other scripts with a short ending glued on, so that "कलकत्ता" is a city and not tomorrow.
String _any(String list) {
  final words = [for (final w in list.split(' ')) w.replaceAll('_', r'\s+')]..sort((a, b) => b.length.compareTo(a.length));
  final whole = words.where((w) => w.codeUnitAt(0) < 0x80).join('|');
  final rest = words.where((w) => w.codeUnitAt(0) >= 0x80).join('|');
  return '(?:${[if (whole.isNotEmpty) '\\b(?:$whole)\\b', if (rest.isNotEmpty) '(?<![\\p{L}\\p{M}])(?:$rest)[\\p{L}\\p{M}]{0,4}(?![\\p{L}\\p{M}])'].join('|')})';
}

RegExp _rx(String s) => RegExp(s, caseSensitive: false, unicode: true);

final _after = _rx(
  _any(
    'the_day_after_tomorrow day_after_tomorrow day_after parson parso परसों परसो परवा પરમ_દિવસ પરમદિવસ ਪਰਸੋਂ পরশু '
    'ପଅରଦିନ நாளை_மறுநாள் நாளன்னைக்கு ఎల్లుండి ನಾಡಿದ್ದು മറ്റന്നാൾ پرسوں',
  ),
);
final _tomorrow = _rx(
  _any(
    'tomorrow tomorow tommorow tommorrow tmrw tmr kal कल उद्या આવતીકાલ કાલે ਕੱਲ੍ਹ ਕੱਲ ਭਲਕੇ আগামীকাল কাল ଆସନ୍ତାକାଲି '
    'କାଲି நாளை రేపు ನಾಳೆ നാളെ کل',
  ),
);
final _today = _rx(_any('today aaj आज આજ ਅੱਜ আজ ଆଜି இன்று இன்னைக்கு இன்றைக்கு ఈరోజు ఈ_రోజు నేడు ఇవాళ ಇಂದು ಇವತ್ತು ഇന്ന് آج'));

/// "Tonight" is a day and a part of it.
final _tonight = _rx(r'\btonight\b');

const _days = [
  'monday mondays somwar somvar सोमवार સોમવાર ਸੋਮਵਾਰ সোমবার ସୋମବାର திங்கட்கிழமை திங்கள் సోమవారం ಸೋಮವಾರ തിങ്കളാഴ്ച سوموار',
  'tuesday tuesdays tues mangalwar mangalvar मंगलवार मंगळवार મંગળવાર ਮੰਗਲਵਾਰ মঙ্গলবার ମଙ୍ଗଳବାର செவ்வாய் మంగళవారం ಮಂಗಳವಾರ ചൊവ്വാഴ്ച منگل',
  'wednesday wednesdays budhwar budhvar बुधवार બુધવાર ਬੁੱਧਵਾਰ বুধবার ବୁଧବାର புதன் బుధవారం ಬುಧವಾರ ബുധനാഴ്ച بدھ',
  'thursday thursdays thurs guruwar guruvar गुरुवार ગુરુવાર ਵੀਰਵਾਰ বৃহস্পতিবার ଗୁରୁବାର வியாழன் வியாழ గురువారం ಗುರುವಾರ വ്യാഴാഴ്ച جمعرات',
  'friday fridays shukrawar shukravar शुक्रवार શુક્રવાર ਸ਼ੁੱਕਰਵਾਰ শুক্রবার ଶୁକ୍ରବାର வெள்ளி శుక్రవారం ಶುಕ್ರವಾರ വെള്ളിയാഴ്ച جمعہ',
  'saturday saturdays shaniwar shanivar शनिवार શનિવાર ਸ਼ਨੀਵਾਰ শনিবার ଶନିବାର சனிக்கிழமை சனி శనివారం ಶನಿವಾರ ശനിയാഴ്ച سنیچر',
  'sunday sundays raviwar ravivar itwar रविवार इतवार રવિવાર ਐਤਵਾਰ রবিবার ରବିବାର ஞாயிறு ஞாயிற்றுக்கிழமை ఆదివారం ಭಾನುವಾರ ഞായറാഴ്ച اتوار',
];

/// "Sun" and "sat" alone are other words too: they need "on" before them or an hour after them.
const _short = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];

/// "Shaniwar Wada", "Raviwar Peth": a place that is named after a day.
final _weekdays = [
  for (final (i, d) in _days.indexed)
    _rx(
      '\\b(?:on|this|next|coming)\\s+${_short[i]}\\b|\\b${_short[i]}\\b(?=\\s+(?:at\\b|\\d|morning|afternoon|evening|night))|'
      '(?:\\b(?:on|this|next|coming|agle)\\s+)?${_any(d)}(?!\\s*(?:(?:[wv]aa?da|peth|market|tala[ovb]|chowk)\\b|वाड|पेठ|तलाव|तालाब|चौक))'
      '(?:\\s*(?:ko\\b|को|ला))?',
    ),
];

/// Part of the day: its usual hour, and its words.
final _parts = [
  (8, _rx('(?:\\b(?:in the|this)\\s+)?${_any('morning subah subha सुबह सकाळ સવાર ਸਵੇਰ সকাল ସକାଳ காலை ఉదయం పొద్దున ಬೆಳಗ್ಗೆ ಬೆಳಿಗ್ಗೆ രാവിലെ صبح')}')),
  (
    14,
    _rx(
      '(?:\\b(?:in the|this)\\s+)?${_any('afternoon dopahar dopaher dopehar दोपहर दुपार બપોર ਦੁਪਹਿਰ দুপুর ଅପରାହ୍ନ மதியம் பிற்பகல் మధ్యాహ్నం ಮಧ್ಯಾಹ್ನ ഉച്ച دوپہر')}',
    ),
  ),
  (
    18,
    _rx(
      '(?:\\b(?:in the|this)\\s+)?${_any('evening shaam sham शाम संध्याकाळ सायंकाळ સાંજ ਸ਼ਾਮ সন্ধ্যা বিকেল ସନ୍ଧ୍ୟା மாலை சாயங்காலம் సాయంత్రం ಸಂಜೆ വൈകുന്നേരം വൈകിട്ട് شام')}',
    ),
  ),
  (20, _rx('(?:\\b(?:at|in the|this)\\s+)?${_any('night raat रात રાત ਰਾਤ রাত ରାତି இரவு రాత్రి ರಾತ್ರಿ രാത്രി رات')}')),
];

const _months =
    'jan january जनवरी जानेवारी|feb february फरवरी फ़रवरी फेब्रुवारी|mar march मार्च|apr april अप्रैल एप्रिल|may मई|jun june जून|'
    'jul july जुलाई जुलै|aug august अगस्त ऑगस्ट|sep sept september सितंबर सप्टेंबर|oct october अक्टूबर ऑक्टोबर|nov november नवंबर नोव्हेंबर|'
    'dec december दिसंबर डिसेंबर';
final _monthNo = {
  for (final (i, group) in _months.split('|').indexed)
    for (final w in group.split(' ')) w: i + 1,
};
final _month = '(${(_monthNo.keys.toList()..sort((a, b) => b.length.compareTo(a.length))).join('|')})(?![a-z])';
final _dateDayFirst = _rx('(?:\\bon\\s+)?(?:\\bthe\\s+)?\\b(\\d{1,2})(?:st|nd|rd|th)?(?:\\s+of)?\\s*$_month(?:,?\\s*(20\\d\\d))?');
final _dateMonthFirst = _rx('(?:\\bon\\s+)?\\b$_month\\s*(\\d{1,2})(?:st|nd|rd|th)?\\b(?:,?\\s*(20\\d\\d))?');
final _dateNumbers = _rx(r'(?:\bon\s+)?\b(\d{1,2})/(\d{1,2})(?:/(20\d\d|\d\d))?\b');
final _dateOnlyDay = _rx(r'\b(?:on\s+)?the\s+(\d{1,2})(?:st|nd|rd|th)\b');

// ---- numbers and clocks -----------------------------------------------------------------------------------------------------------------

const _number = {
  'one': 1.0, 'two': 2.0, 'three': 3.0, 'four': 4.0, 'five': 5.0, 'six': 6.0, 'seven': 7.0, 'eight': 8.0, 'nine': 9.0, 'ten': 10.0, //
  'eleven': 11.0, 'twelve': 12.0, 'fifteen': 15.0, 'twenty': 20.0, 'thirty': 30.0, 'forty five': 45.0,
  'ek': 1.0, 'do': 2.0, 'teen': 3.0, 'char': 4.0, 'chaar': 4.0, 'paanch': 5.0, 'panch': 5.0, 'chhe': 6.0, 'chhah': 6.0, 'saat': 7.0,
  'aath': 8.0, 'nau': 9.0, 'das': 10.0, 'gyarah': 11.0, 'barah': 12.0, 'pandrah': 15.0, 'bees': 20.0, 'tees': 30.0,
  'एक': 1.0, 'दो': 2.0, 'दोन': 2.0, 'तीन': 3.0, 'चार': 4.0, 'पांच': 5.0, 'पाँच': 5.0, 'पाच': 5.0, 'छह': 6.0, 'छः': 6.0, 'छे': 6.0, 'सहा': 6.0,
  'सात': 7.0, 'आठ': 8.0, 'नौ': 9.0, 'नऊ': 9.0, 'दस': 10.0, 'दहा': 10.0, 'ग्यारह': 11.0, 'अकरा': 11.0, 'बारह': 12.0, 'बारा': 12.0, 'पंद्रह': 15.0,
  'बीस': 20.0, 'वीस': 20.0, 'तीस': 30.0,
};
const _amount = {
  'half an': 0.5, 'half a': 0.5, 'half': 0.5, 'aadha': 0.5, 'aadhe': 0.5, 'adhe': 0.5, 'आधा': 0.5, 'आधे': 0.5, 'अर्ध्या': 0.5, 'अर्धा': 0.5, //
  'an': 1.0, 'a': 1.0, 'dedh': 1.5, 'डेढ़': 1.5, 'दीड': 1.5, 'dhai': 2.5, 'ढाई': 2.5, 'अडीच': 2.5, 'a couple of': 2.0,
  ..._number,
};
String _of(Map<String, double> words) => (words.keys.toList()..sort((a, b) => b.length.compareTo(a.length))).join('|');

final _n = '(\\d{1,3}(?:\\.\\d)?|(?<![\\p{L}\\p{M}])(?:${_of(_amount)}))';
const _minutes = r"(?:minutes?|mins?|मिनट|मिनिट|মিনিট|મિનિટ|ਮਿੰਟ|நிமிட|నిమిష|ನಿಮಿಷ|മിനിറ്റ|منٹ)";
const _hours = r"(?:hours?|hrs?|ghan?t[ae]|घंट|तास|ঘণ্টা|કલાક|ਘੰਟ|மணி\s*நேர|గంట(?!లకు)|ಗಂಟೆ(?!ಗೆ)|മണിക്കൂ|گھنٹ)";
const _dayUnit = r"(?:days?\b|din\b|दिन|दिवस|দিন|દિવસ|ਦਿਨ|நாட்|నాట|రోజు|ದಿನ|ദിവസ|دن)";
const _weekUnit = r"(?:weeks?\b|hafte\b|हफ़्त|हफ्त|आठवड)";
const _tail = r"[\p{L}\p{M}]*";
const _later = r"(?:baad|bad|mein|me|later|from\s+now)\b|(?:के\s*)?बाद|में|नंतर|পরে|પછી|ਬਾਅਦ|ਵਿੱਚ|கழித்து|பிறகு|తర్వాత|ನಂತರ|കഴിഞ്ഞ|بعد|میں";

final _longSpan = _rx('\\b(?:in|after)\\s+(\\d{1,2})\\s*$_hours$_tail\\s*(?:and\\s+)?(\\d{1,2})\\s*$_minutes');
final _halfMore = _rx('\\b(?:in|after)\\s+(?:an|one|1)\\s+hour\\s+and\\s+a\\s+half\\b');

/// The unit stands in the group after the number.
final _inSpan = _rx('\\b(?:in|after)\\s+(?:the\\s+next\\s+)?$_n\\s*($_minutes|$_hours|$_dayUnit|$_weekUnit)$_tail(?:\\s*time\\b)?');
final _spanLater = _rx('$_n\\s*($_minutes|$_hours|$_dayUnit|$_weekUnit)$_tail\\s*(?:ke\\s+)?(?:$_later)');

/// "20 minutes before my train", "every day at 8": not a moment that can be worked out here.
final _notHere = _rx(
  '$_n\\s*(?:$_minutes|$_hours|$_dayUnit)$_tail\\s*(?:before|early|earlier|prior|pehle|ke\\s+pehle|पहले|आधी)|'
  r'\b(?:every|each|daily|everyday|roz|rozana|weekly|har\s+(?:din|subah|sham|shaam|raat|hafte|mahine))\b|रोज|दररोज|हर\s+(?:दिन|सुबह|शाम|रात|हफ)|প্রতিদিন|દરરોજ|தினமும்|ప్రతి|ಪ್ರತಿ|എല്ലാ|'
  r'\b(?:when|once|as soon as|before|until|till|unless|if)\s+(?:i|we|it|the|my|our|you)\b|\bpahu?n?ch\w*|पहु[ंँ]च|पोहोच|पोहच',
);

const _ampm = r"(?:\s*([ap])\.?\s?m\b\.?)";
const _oclock =
    r"(?:baj[ae]y?\b|o'?\s?clock\b|बजे|वाजता|वाजत|वाजले|টায়|টার|বাজে|વાગ્યે|વાગે|ਵਜੇ|ବେଳେ|ଟାରେ|மணிக்கு|மணி(?!\s*நேர)|గంటలకు|ಗಂಟೆಗೆ|മണിക്ക്(?!ൂ)|بجے)";
const _at = r"(?:\b(?:at|by|around|about|@)\s*)";
final _clockWord = '(?<![\\p{L}\\p{M}])(${_of(_number)})';

/// In the order they are tried; each gives (hour, minute, "a" or "p" or nothing, whether it can only mean one hour).
final _clocks = <(RegExp, (int, int, String?, bool) Function(Match))>[
  (_rx('$_at?\\b(\\d{1,2})[:.](\\d{2})$_ampm'), (m) => (int.parse(m[1]!), int.parse(m[2]!), m[3]!.toLowerCase(), true)),
  (_rx('$_at?\\b(\\d{1,2})$_ampm'), (m) => (int.parse(m[1]!), 0, m[2]!.toLowerCase(), true)),
  (
    _rx('$_at?\\b(\\d{1,2}):(\\d{2})\\b(?:\\s*$_oclock)?'),
    (m) => (int.parse(m[1]!), int.parse(m[2]!), null, m[1]!.startsWith('0') || int.parse(m[1]!) > 12),
  ),
  (_rx('$_at?\\bhalf\\s+past\\s+(\\d{1,2}|${_of(_number)})\\b'), (m) => (_int(m[1]!), 30, null, false)),
  (_rx('$_at?\\b(?:a\\s+)?quarter\\s+past\\s+(\\d{1,2}|${_of(_number)})\\b'), (m) => (_int(m[1]!), 15, null, false)),
  (_rx('$_at?\\b(?:a\\s+)?quarter\\s+to\\s+(\\d{1,2}|${_of(_number)})\\b'), (m) => ((_int(m[1]!) + 10) % 12 + 1, 45, null, false)),
  // Half past, quarter past and quarter to, said before the hour in Hindi and Marathi.
  (_rx('(?:\\bsaa?[dr]h?[ae]\\b|साढ़े|साढे|साडे)\\s*(\\d{1,2}|${_of(_number)})(?:\\s*$_oclock)?'), (m) => (_int(m[1]!), 30, null, false)),
  (_rx('(?:\\bsava\\b|सवा)\\s*(\\d{1,2}|${_of(_number)})\\s*$_oclock'), (m) => (_int(m[1]!), 15, null, false)),
  (_rx('(?:\\bpaune?\\b|पौने|पावणे)\\s*(\\d{1,2}|${_of(_number)})\\s*$_oclock'), (m) => ((_int(m[1]!) + 10) % 12 + 1, 45, null, false)),
  (_rx('$_at?(?:\\b12\\s+)?\\b(?:noon|midday)\\b'), (_) => (12, 0, 'p', true)),
  (_rx('$_at?\\bmidnight\\b'), (_) => (12, 0, 'a', true)),
  (_rx('$_at?\\b(\\d{1,2})\\s*$_oclock'), (m) => (int.parse(m[1]!), 0, null, int.parse(m[1]!) > 12)),
  (_rx('$_clockWord\\s*$_oclock'), (m) => (_int(m[1]!), 0, null, false)),
  // A bare number only after "at", and never an amount or a house number.
  (
    _rx('\\b(?:at|by|@)\\s*(\\d{1,2})\\b(?!\\s*(?:%|/|-|rs|rupees?|people|persons?|km|percent|[a-z]{2,}\\s+(?:road|street|nagar)))'),
    (m) => (int.parse(m[1]!), 0, null, int.parse(m[1]!) > 12),
  ),
  (_rx('\\b(?:at|by)\\s+(one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)\\b'), (m) => (_int(m[1]!), 0, null, false)),
];
int _int(String s) => int.tryParse(s) ?? (_number[s.toLowerCase()] ?? 0).round();

final _greeting = _rx(r'\bgood\s+(?:morning|afternoon|evening|night)\b');

/// Who wants to be woken at five means the morning.
final _early = _rx(r'\bwake\b|\bget up\b|\b(?:uth|jaga)\w*|उठ|जगा|\bsunrise\b');

// ---- reading ----------------------------------------------------------------------------------------------------------------------------

/// Digits of the Indian scripts as 0 to 9; every one keeps its place in the text.
String _digits(String s) => String.fromCharCodes([
  for (final r in s.codeUnits)
    switch (r) {
      >= 0x0660 && <= 0x0669 => r - 0x0660 + 0x30,
      >= 0x06F0 && <= 0x06F9 => r - 0x06F0 + 0x30,
      >= 0x0966 && <= 0x0D6F when r % 0x80 >= 0x66 && r % 0x80 <= 0x6F => r % 0x80 - 0x66 + 0x30,
      0x2019 => 0x27,
      _ => r,
    },
]);

/// The moment in [said], or null when none is named or it cannot be worked out here. It may lie behind [now]: "today at 5", said at six.
WhenSaid? whenSaid(String said, DateTime now) {
  var text = _digits(said);
  if (_notHere.hasMatch(text)) return null;
  final cut = <(int, int)>[];
  Match? take(RegExp rx) {
    final m = rx.firstMatch(text);
    if (m == null) return null;
    cut.add((m.start, m.end));
    text = text.replaceRange(m.start, m.end, ' ' * (m.end - m.start));
    return m;
  }

  WhenSaid done(DateTime at, {bool timed = true}) {
    var rest = _digits(said);
    for (final (a, b) in cut) {
      rest = rest.replaceRange(a, b, ' ' * (b - a));
    }
    return WhenSaid(at, timed: timed, rest: rest.replaceAll(RegExp(r'\s+'), ' ').trim());
  }

  take(_greeting);
  final today = DateTime(now.year, now.month, now.day);
  DateTime plus(int days) => DateTime(today.year, today.month, today.day + days);
  DateTime? day;

  // A stretch of time from now.
  if (take(_longSpan) case final m?) return done(now.add(Duration(hours: int.parse(m[1]!), minutes: int.parse(m[2]!))));
  if (take(_halfMore) != null) return done(now.add(const Duration(minutes: 90)));
  if (take(_inSpan) ?? take(_spanLater) case final m?) {
    final n = double.tryParse(m[1]!) ?? _amount[m[1]!.toLowerCase().replaceAll(RegExp(r'\s+'), ' ')] ?? 0;
    if (n <= 0) return null;
    if (_rx('^$_minutes').hasMatch(m[2]!)) return done(now.add(Duration(seconds: (n * 60).round())));
    if (_rx('^$_hours').hasMatch(m[2]!)) return done(now.add(Duration(minutes: (n * 60).round())));
    day = plus((n * (_rx('^$_weekUnit').hasMatch(m[2]!) ? 7 : 1)).round());
  }

  // The day.
  DateTime? date(int d, int month, String? year) {
    if (month < 1 || month > 12 || d < 1 || d > 31) return null;
    final y = year == null ? null : int.parse(year) + (year.length == 2 ? 2000 : 0);
    var at = DateTime(y ?? now.year, month, d);
    if (y == null && at.isBefore(today)) at = DateTime(now.year + 1, month, d);
    return at.day == d ? at : null; // the 31st of a month that has none
  }

  var night = false;
  if (day == null) {
    if (take(_dateDayFirst) case final m?) {
      day = date(int.parse(m[1]!), _monthNo[m[2]!.toLowerCase()]!, m[3]);
      if (day == null) return null;
    } else if (take(_dateMonthFirst) case final m?) {
      day = date(int.parse(m[2]!), _monthNo[m[1]!.toLowerCase()]!, m[3]);
      if (day == null) return null;
    } else if (take(_dateNumbers) case final m?) {
      day = date(int.parse(m[1]!), int.parse(m[2]!), m[3]);
      if (day == null) return null;
    } else if (take(_dateOnlyDay) case final m?) {
      final d = int.parse(m[1]!);
      day = DateTime(now.year, now.month + (d < now.day ? 1 : 0), d);
      if (day.day != d) return null;
    } else if (take(_after) != null) {
      day = plus(2);
    } else if (take(_tomorrow) != null) {
      day = plus(1);
    } else if (take(_tonight) != null) {
      day = today;
      night = true;
    } else if (take(_today) != null) {
      day = today;
    }
  }
  var weekday = false;
  if (day == null) {
    for (final (i, rx) in _weekdays.indexed) {
      if (take(rx) case final m?) {
        final ahead = (i + 1 - now.weekday) % 7;
        day = plus(ahead == 0 && _rx(r'\b(?:next|coming|agle)\b').hasMatch(m[0]!) ? 7 : ahead);
        weekday = ahead == 0;
        break;
      }
    }
  }

  // The hour, and the part of the day that says which of the two it is.
  (int, int, String?, bool)? clock;
  for (final (rx, read) in _clocks) {
    if (take(rx) case final m?) {
      clock = read(m);
      break;
    }
  }
  int? part = night ? 20 : null;
  for (final (h, rx) in _parts) {
    final m = part == null ? rx.firstMatch(text) : null;
    if (m == null) continue;
    // "The night train at 5 pm": there it belongs to the train.
    final beside = cut.any((c) => text.substring(m.end <= c.$1 ? m.end : c.$2.clamp(0, m.start), m.end <= c.$1 ? c.$1 : m.start).trim().length < 3);
    if (clock != null && clock.$4 && !beside) continue;
    part = h;
    if (clock == null || beside) take(rx);
  }

  if (clock == null) {
    if (part == null && day == null) return null;
    var at = DateTime((day ?? today).year, (day ?? today).month, (day ?? today).day, part ?? 9);
    if (!at.isAfter(now)) {
      if (day == null || weekday) {
        at = at.add(Duration(days: weekday ? 7 : 1));
      } else if (part == null) {
        return null; // "today", and nothing of when
      }
    }
    return done(at, timed: false);
  }
  var (h, minute, half, sure) = clock;
  if (h > 24 || minute > 59 || half != null && (h < 1 || h > 12)) return null;
  if (h == 24) h = 0;
  DateTime on(DateTime d, int hour) => DateTime(d.year, d.month, d.day, hour, minute);

  if (half != null) {
    h = h % 12 + (half == 'p' ? 12 : 0);
    // Midnight of a day is the one at its end.
    final next = half == 'a' && h == 0 && _rx(r'\bmidnight\b').hasMatch(said);
    if (day != null && !weekday) return done(on(next ? DateTime(day.year, day.month, day.day + 1) : day, h));
  } else if (!sure && h <= 12 && part != null) {
    final hour = h % 12;
    final late = part == 20 && (h == 12 || h <= 4); // two at night: after midnight
    h = part == 8 || late || part == 14 && h == 11 ? hour : hour + 12;
    if (late && day != null) return done(on(DateTime(day.year, day.month, day.day + (day == today && now.hour <= 4 ? 0 : 1)), h));
  } else if (!sure && h >= 1 && h <= 12) {
    final early = _early.hasMatch(said);
    if (day != null && day != today) {
      h = early ? h % 12 : (h <= 6 ? h + 12 : h); // tomorrow at five: the afternoon; at nine: the morning
    } else {
      // The next time a clock shows it while people are awake.
      final hours = early
          ? [h % 12]
          : [
              for (final x in [h % 12, h % 12 + 12])
                if (x >= 6 && x <= 23 || x == 0 && h == 12) x,
            ];
      final soon = [
        for (final d in [today, if (day == null) plus(1)])
          for (final x in hours) on(d, x),
      ]..removeWhere((t) => !t.isAfter(now));
      if (soon.isNotEmpty) return done(soon.reduce((a, b) => a.isBefore(b) ? a : b));
      h = hours.isEmpty ? h : hours.last;
    }
  }
  var at = on(day ?? today, h);
  if (!at.isAfter(now) && (day == null || weekday)) at = on(plus(weekday ? 7 : 1), h);
  return done(at);
}

// ---- reminders --------------------------------------------------------------------------------------------------------------------------

final _wants = _rx(
  r"\bremind\s+me\b|\b(?:set|add|create|make|put)\b.{0,20}\b(?:reminder|alarm)\b|\bwake\s+me\b|\bdon'?t\s+let\s+me\s+(?:forget|miss)\b|"
  r"\byaad\s+(?:dila|kara|dilwa)\w*|\b(?:reminder|alarm)\s+(?:laga|set|add)\w*|"
  r"याद\s+(?:दिला|करा)|(?:रिमाइंडर|अलार्म)|आठवण\s+(?:कर|दे)|நினைவூட்ட|ஞாபகப்படுத்த|గుర్తు\s?చే|ನೆನಪಿಸ|ನೆನಪು\s+ಮಾಡ|"
  r"ഓർമ്മിപ്പിക്ക|ഓർമിപ്പിക്ക|মনে\s+করি|યાદ\s+(?:કરાવ|અપાવ)|ਯਾਦ\s+(?:ਕਰਵਾ|ਦਿਵਾ|ਕਰਾ)|ମନେ\s+ପକା|یاد\s+(?:دل|کرا)",
);
final _about = _rx(
  r"\b(?:cancel|delete|remove|show|list|which|what|how|why|did|do\s+you|have\s+you|stop|turn\s+off|change|edit|hata\w*|band)\b|हटा|बंद\s+कर|\bcan\s+i\b",
);

/// Somebody asks to be reminded of something, and does not ask about the reminders they have.
bool wantsReminder(String said) => said.length < 200 && _wants.hasMatch(said) && !_about.hasMatch(said.replaceAll(_wants, ' '));

final _asking = [
  _rx(r"^[^\p{L}\p{M}\p{N}]*(?:(?:hey|hi|ok|okay|please|pls|plz|saarthi|sarthi|bhai|yaar|and|also|can\s+you|could\s+you|will\s+you)\b\W*)+"),
  _rx(
    r"\b(?:please\s+)?remind\s+me\b(?:\s+(?:to|that|about|of|for))?|\b(?:set|add|create|make|put)\s+(?:me\s+)?(?:an?\s+|the\s+)?(?:reminder|alarm)\b(?:\s+(?:to|for|that|about|of))?|"
    r"\bdon'?t\s+let\s+me\s+(?:forget|miss)\b(?:\s+(?:to|that|about))?",
  ),
  _rx(
    r"\b(?:mujhe|muje|mereko|hume|humein)\b|\b(?:ka|ki|ke\s+liye)?\s*(?:reminder|alarm)\s+(?:laga|set|add)\w*(?:\s+(?:do|dena|dijiye|karo|kar\s+do|kar))?|"
    r"\b(?:ki\s+)?yaad\s+(?:dila|kara|dilwa)\w*(?:\s+(?:do|dena|dijiye|de|dijiyega))?",
  ),
  _rx(
    r"मुझे|मला|हमें|(?:की\s+|का\s+)?याद\s+(?:दिला|करा)[\p{L}\p{M}]*(?:\s+(?:दो|देना|दीजिए|दीजिएगा))?|(?:का\s+|चा\s+)?(?:रिमाइंडर|अलार्म)\s*(?:लगा|सेट|लाव)?[\p{L}\p{M}]*(?:\s+(?:दो|देना|दीजिए|करो|कर\s+दो|करा))?|"
    r"(?:ची\s+)?आठवण\s+(?:कर|दे)[\p{L}\p{M}]*(?:\s+(?:दे|द्या)(?![\p{L}\p{M}]))?",
  ),
  _rx(
    r"(?:எனக்கு\s+)?(?:நினைவூட்ட|ஞாபகப்படுத்த)[\p{L}\p{M}]*|(?:నాకు\s+)?గుర్తు\s?చే[\p{L}\p{M}]*|(?:ನನಗೆ\s+)?(?:ನೆನಪಿಸ|ನೆನಪು\s+ಮಾಡ)[\p{L}\p{M}]*|(?:എന്നെ\s+)?(?:ഓർമ്മിപ്പിക്ക|ഓർമിപ്പിക്ക)[\p{L}\p{M}]*|"
    r"(?:আমাকে\s+)?মনে\s+করি[\p{L}\p{M}]*(?:\s+দ[\p{L}\p{M}]*)?|(?:મને\s+)?યાદ\s+(?:કરાવ|અપાવ)[\p{L}\p{M}]*|(?:ਮੈਨੂੰ\s+)?ਯਾਦ\s+(?:ਕਰਵਾ|ਦਿਵਾ|ਕਰਾ)[\p{L}\p{M}]*(?:\s+ਦ[\p{L}\p{M}]*)?|"
    r"(?:ମୋତେ\s+)?ମନେ\s+ପକା[\p{L}\p{M}]*(?:\s+ଦ[\p{L}\p{M}]*)?|(?:مجھے\s+)?یاد\s+(?:دل|کرا)[\p{L}\p{M}]*(?:\s+د[\p{L}\p{M}]*)?",
  ),
];
final _edges = _rx(
  r"^(?:[^\p{L}\p{M}\p{N}]|\b(?:to|that|about|for|of|at|on|by|and|ki|ke|ko|ka|se|par)\b|(?:कि|की|के|को|का|ला|से)(?=\s|$))+|"
  r"(?:[\s,;:.!?-]|\b(?:at|on|by|and|to|for|ki|ke|ko|ka|se|par|please|pls|plz|bhai|yaar)\b|(?<=\s)(?:कि|की|के|को|का|ला|से|पर))+$",
);

/// What it is about, without the asking and the time: "Call the hotel". Empty when they said nothing of it.
String reminderNote(String rest) {
  var s = rest.replaceFirst(_rx(r'\bwake\s+me(?:\s+up)?\b'), 'wake up');
  for (final rx in _asking) {
    s = s.replaceAll(rx, ' ');
  }
  for (var i = 0; i < 3; i++) {
    s = s.trim().replaceAll(_edges, '');
  }
  s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return s.isEmpty ? '' : s[0].toUpperCase() + s.substring(1);
}
