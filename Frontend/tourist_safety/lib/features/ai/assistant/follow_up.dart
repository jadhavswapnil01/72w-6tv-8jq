// lib/features/ai/assistant/follow_up.dart
//
// What a question means that does not stand by itself: "ticket price?" after "Amber Fort timings", "and in Shimla?", "which hotel did you
// suggest?". Of 16 such questions the guides answered 2 as they were typed and 14 together with the question before; a short question about
// something of its own ("good food in Shimla") finds less when the one before is mixed into it (26 December 2026).
import '../../guide/city_pack.dart';
import 'assistant_tool_data.dart' show placeSaid;
import 'guide_answer.dart' show asking;
import 'guide_topics.dart' show townsSaid;

final _points = RegExp(
  r"\b(?:it|its|it['’]s|they|them|those|the same|(?:that|which|this|the (?:first|second|third|last|other|cheaper|nearest)) one|us(?:k[aie]|me|se)|unk[aie]|is(?:k[aie]|me|se)|wahan|waha|vahan|udhar|woh)\b|"
  r'(?:^|\s)(?:उस(?:का|की|के|में|से)|इस(?:का|की|के|में|से)|वहाँ|वहां|वो|वह|त्याच[ाीे]|त्यात|तिथे|तिकडे)(?=\s|$|[?.,!])|\bthere\W*$|\bthat\W*$',
  caseSensitive: false,
);

/// "Is there an ATM", "is it raining", "what time is it": these words point at nothing.
final _thereIs = RegExp(r'\b(?:is|are|was|were|will) there\b|\bthere (?:is|are)\b', caseSensitive: false);
final _weather = RegExp(
  r"\b(?:is|will|does|was) it (?:be |going to |still )*(?:rain|snow|cold|hot|warm|sunny|cloudy|windy|humid|late|dark|safe|true|possible|ok(?:ay)?|legal)\w*|\bwhat time is it\b|\bit (?:rains?|snows?)\b|^\W*(?:what|who|how) are you\b",
  caseSensitive: false,
);
final _goesOn = RegExp(r'^\W*(?:and|also|but|then|what about|how about|or|aur|toh?|phir|fir|ani|मग|और|तो|आणि)(?=\s)', caseSensitive: false);

/// Words that ask for something of a thing without naming it, in the languages people type here.
const _ofAThing = {
  'ticket', 'tickets', 'fare', 'rate', 'rates', 'permission', 'photography', 'photo', 'photos', 'camera', 'parking', 'dress', 'code', 'rush', 'crowd', 'crowded', //
  'busy', 'show', 'guide', 'inside', 'outside', 'book', 'booking', 'online', 'bus', 'auto', 'taxi', 'train', 'cab', 'closing', 'opening', 'fountain', 'light', 'lights',
  'kids', 'children', 'child', 'student', 'students', 'discount', 'wheelchair', 'stairs', 'steps', 'lift', 'toilet', 'toilets', 'food', 'water', 'day', 'timings', 'entry',
  'much', 'required', 'address', 'location', 'cheaper', 'better', 'closer', 'nearer', 'one', 'ones', 'another', 'reviews', 'rating', 'sunday', 'monday', 'weekend',
  'kya', 'hai', 'hain', 'ka', 'ki', 'ke', 'ko', 'se', 'mein', 'me', 'par', 'pe', 'tak', 'kitna', 'kitne', 'kitni', 'kab', 'kahan', 'kaha', 'kaise', 'kaisa', 'kaisi', 'kyu', 'kyun', 'kaun',
  'kaunsa', 'khula', 'khulta', 'khulega', 'band', 'hota', 'hoti', 'hote', 'tha', 'thi', 'the', 'bana', 'bani', 'jaye', 'jaaye', 'jaise', 'jana', 'jaana', 'milegi', 'milega', 'milti', 'milta',
  'lagta', 'lagega', 'lagti', 'samay', 'paisa', 'paise', 'rupaye', 'din', 'raat', 'subah', 'shaam', 'bhi', 'aur', 'ek', 'na', 'to', 'bhai', 'ji', 'dur', 'door', 'sakte', 'sakta', 'sakti', 'hoga', 'hogi',
  'kisne', 'banaya', 'kahi', 'kiti', 'kadhi', 'kuthe', 'kase', 'aahe', 'ahe', 'ola', 'uber',
  'क्या', 'है', 'हैं', 'का', 'की', 'के', 'को', 'से', 'में', 'पर', 'तक', 'कितना', 'कितने', 'कितनी', 'कब', 'कहाँ', 'कहां', 'कैसे', 'क्यों', 'किसने', 'बनाया', 'बना', 'था', 'थी', 'थे', 'और', 'भी', 'टिकट',
  'समय', 'खुला', 'खुलता', 'बंद', 'होता', 'होती', 'जाना', 'जाएँ', 'जाएं', 'मिलेगी', 'मिलेगा', 'बस', 'किती', 'कधी', 'कुठे', 'कसे', 'आहे', 'तिकीट', 'वेळ',
};
final _wordRe = RegExp(r"[\p{L}\p{M}]+(?:['’][a-z]+)?", unicode: true);

/// What it is about, as far as it says so itself.
List<String> _subject(String said) => [
  for (final m in _wordRe.allMatches(said.toLowerCase()))
    if (m[0]!.length > 1 && !asking.contains(m[0]) && !_ofAThing.contains(m[0])) m[0]!,
];

/// Whether [said] only makes sense with what was said before it.
bool leans(String said, List<CityPack> packs) {
  final words = _wordRe.allMatches(said).length;
  if (words == 0 || words > 9 || looksBack(said)) return false;
  if (_goesOn.hasMatch(said) || words <= 3 && _onlyPlace(said) != null) return true;
  if (placeSaid(packs, said) != null || townsSaid(packs, said).isNotEmpty) return false;
  if (_here.hasMatch(said) || _weather.hasMatch(said)) return false; // where they stand, not what was talked about
  return _points.hasMatch(said.replaceAll(_thereIs, ' ')) || _subject(said).isEmpty;
}

final _here = RegExp(r'\b(?:here|this (?:place|temple|fort|museum|palace|area)|yahan|yaha|idhar|near ?(?:me|by)|now)\b|यहाँ|यहां|इथे|येथे', caseSensitive: false);

/// A question and what was answered to it.
typedef Asked = (String question, String answer);

/// What a question means. [full]: with what it leans on; as it was typed where it leans on nothing. [whole]: a place or town was put in, so it
/// makes sense by itself now; without that a model still needs to see what was said before.
typedef Meant = ({String full, bool leans, bool whole});

final _in = RegExp(r'\bin\s+(?:the\s+)?([a-z]{3,})\b|\b([a-z]{3,})\s+(?:mein|main)\b', caseSensitive: false);
final _noPlace = RegExp(
  r'^(?:morning|evening|afternoon|night|winter|summer|monsoon|january|february|march|april|may|june|july|august|september|october|november|december|'
  r'jan|feb|mar|apr|jun|jul|aug|sep|sept|oct|nov|dec|one|two|three|four|five|six|ten|day|days|week|hour|hours|minutes|time|the|our|your|his|her|its|all|any|'
  r'total|advance|general|detail|short|cash|rupees|hindi|english|marathi|budget|front|order|fact|this|that|these|those|here|there|town|city|area|chat|case|'
  r'hotel|room|train|bus|car|cab|auto|raat|subah|shaam|dopahar|din|beech|baad|baare|aakhir|kitne|kitna|yahan|wahan|hum|aur|usme|isme)$',
  caseSensitive: false,
);

/// What [said] names after "in", or before "mein", as a place would be: also towns no guide here knows.
Iterable<String> placesIn(String said) => [for (final m in _in.allMatches(said)) (m[1] ?? m[2])!].where((w) => !_noPlace.hasMatch(w));

/// "In Udaipur", "Goa mein": the place, when nothing else is said.
String? _onlyPlace(String said) => switch (placesIn(said).toList()) {
  [final place] when _subject(said).every((w) => w == 'in' || w == place.toLowerCase()) => place,
  _ => null,
};

final _bold = RegExp(r'\*\*([^*\n]{3,60}?):?\*\*');

/// [said] with what it leans on: the last question of [before] (oldest first) that stands by itself.
Meant inFull(String said, List<Asked> before, List<CityPack> packs) {
  if (!leans(said, packs)) return (full: said, leans: false, whole: true);
  final last = before.reversed.take(6).where((q) => !leans(q.$1, packs) && !isSmallTalk(q.$1) && !looksBack(q.$1) && q.$1.trim().split(RegExp(r'\s+')).length < 30).firstOrNull;
  if (last == null) return (full: said, leans: true, whole: false);
  final (base, answer) = last;
  final more = said.replaceFirst(_goesOn, '').trim();
  final place = placeSaid(packs, base)?.place.name;
  // "And in Shimla?", "and the zoo?": the same question about something else.
  final to = townsSaid(packs, said), other = placeSaid(packs, said)?.place.name;
  if (other != null || to.length == 1 && _subject(said).length <= 2) {
    final now = other ?? to.single.name;
    var there = base;
    for (final n in [?place, for (final t in townsSaid(packs, base)) ...[t.name, ...t.aliases]]) {
      there = there.replaceAll(RegExp('\\b${RegExp.escape(n)}\\b', caseSensitive: false), now);
    }
    return (full: there != base ? there : '$base $now', leans: true, whole: true);
  }
  if (_onlyPlace(more) case final now?) {
    if (placesIn(base).firstOrNull case final was?) return (full: base.replaceAll(RegExp('\\b$was\\b'), now), leans: true, whole: true);
  }
  if (place != null) return (full: '$place $more', leans: true, whole: true);
  // "Which is the biggest palace?" was answered with one: that is what they go on about.
  final told = {for (final m in _bold.allMatches(answer)) ?placeSaid(packs, m[1]!)?.place.name};
  if (told.length == 1) return (full: '${told.single} $more', leans: true, whole: true);
  return (full: '$base $more', leans: true, whole: false);
}

final _back = RegExp(
  r"\b(?:did|have|had) (?:you|i|we)\b.{0,40}\b(?:say|said|tell|told|suggest\w*|recommend\w*|mention\w*|talk\w*|discuss\w*|decided?|plan(?:ned)?|agreed?|fix(?:ed)?|choose|chose|pick(?:ed)?|want|ask(?:ed)?|gave?|give|book(?:ed)?|list(?:ed)?)\b|"
  r"\byou (?:just |had |have |already )?(?:said|told|suggested|recommended|mentioned|gave|talked|wrote|listed|advised|explained)\b|"
  r"\b(?:i|we) (?:just |had |have |already )?(?:said|told you|mentioned|asked (?:you|about)|talked|discussed|decided|chose|agreed|spoke|planned)\b|"
  r"\b(?:earlier|before) in (?:this|the|our) (?:chat|conversation)\b|\byou remember\b|\bremind me what\b|\bwhat was (?:my|our|the name|that)\b|\bwhat(?:['’]s| is) my budget\b|"
  r"\b(?:bata(?:ya|yi|ye|i)|bola|boli|kaha|suggest kiya|recommend kiya|batla(?:ya|yi)) (?:tha|thi|the)\b|\b(?:pehle|pahle) (?:bata|kaha|bola)\w*|\b(?:aapne|aap ne|tumne|tum ne|tune|maine|mene|humne) .{0,30}\b(?:kaha|bata(?:ya|yi)|bola|suggest|pucha|decide)\b|"
  r"\b(?:mera|meri|mere|hamara|hamari|hamare|humara|humari) .{2,30} (?:tha|thi|the)\W*$|"
  r'(?:बताय[ाी]|बताए|बताई|कहा|बोला|सुझाया) (?:था|थी|थे)|(?:आपने|तुमने|मैंने|हमने).{0,30}(?:कहा|बताय[ाी]|बताई|बोला)|पहले (?:बताया|कहा)|सांगितल[ंेाी]* (?:होत|हो)|(?:तुम्ही|तू|मी) .{0,30}(?:सांगितल|म्हण|म्हट)',
  caseSensitive: false,
);

/// They ask for something out of the chat itself: "which hotel did you suggest", "mera budget kitna tha".
bool looksBack(String said) => _back.hasMatch(said);

final _own = RegExp(
  r'\b(?:my|our|we|us|mera|meri|mere|hamara|hamari|hamare|humara|humari|humare|maza|mazi|maze|amcha|amchi|again)\b|(?:^|\s)(?:मेर[ाीे]|हमार[ाीे]|माझ[ाीे]|आमच[ाीे])(?=\s)',
  caseSensitive: false,
);

/// It is about themselves, which they may have told ("who of us is vegetarian").
bool ofThemselves(String said) => _own.hasMatch(said);

final _then = RegExp(
  r'\b(?:was|were|again)\b|\b(?:tha|thi|the)\W*$|(?:था|थी|थे|होत[ाीें]|होतं)(?:\s+(?:न|ना|ना))?\W*$',
  caseSensitive: false,
);

/// Said of what is over: "udaipur ki train kitne baje thi" may ask for what stands further up, or for what was so long ago.
bool ofThen(String said) => _then.hasMatch(said);

final _small = RegExp(
  r"^\W*(?:(?:hi+|hello|hey+|namaste|namaskar|good (?:morning|afternoon|evening|night)|ok(?:ay)?|k+|yes|yeah|yep|no|nope|fine|sure|great|nice|cool|good|perfect|super|wow|thanks?(?: you)?|thank you|thx|shukriya|dhanyavaa?d|bye|"
  r"haa?n?|nahi+|theek|thik|accha|acha|hmm+|saarthi|there|bhai|ji|so much|a lot|very much|hai|leave it|too costly|नमस्ते|नमस्कार|धन्यवाद|शुक्रिया|हाँ|हां|नहीं|ठीक|अच्छा|जी|है|हो|नको)\W*)+$",
  caseSensitive: false,
);

/// Greetings, thanks, a yes: nothing to come back to.
bool isSmallTalk(String said) => _small.hasMatch(said.trim());

/// What is asked in a long text (a diary, a booking mail, a story with the question at its end). Its other words are no wishes: a page that
/// spoke of "a small shop" and "near the river" was answered with the nearest chemist. [said] itself when it is of ordinary length.
String questionIn(String said) {
  int words(String s) => _wordRe.allMatches(s).length;
  if (words(said) <= 60) return said;
  final parts = [
    for (final p in said.split(RegExp(r'(?<=[.!?।])\s+|\n+')))
      if (words(p) >= 3 && !isSmallTalk(p)) p.trim(),
  ];
  return parts.where((p) => p.contains('?')).lastOrNull ?? parts.lastOrNull ?? said;
}
