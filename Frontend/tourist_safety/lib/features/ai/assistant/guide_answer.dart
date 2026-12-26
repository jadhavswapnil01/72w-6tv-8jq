// lib/features/ai/assistant/guide_answer.dart
//
// What the guides on the phone say to a question, found by meaning (../rag/guide_vectors.dart): the towns and sights it names, where they are
// and where their trip goes decide which guides may answer.
import '../../trips/trip_plan.dart' show TripSpot;
import '../rag/guide_vectors.dart';
import 'alone.dart' show byName, tripAsked;
import 'assistant_tool_data.dart';
import 'assistant_tools.dart';
import 'guide_topics.dart' show namesElsewhere, townsSaid;

/// Null when the guides cannot be searched by meaning on this phone yet.
Future<GuideFound?> askGuides(String said, ToolHost host, {GuideNotes? notes, int most = 12}) async {
  final packs = await host.packs();
  said = await byName(said, host);
  final towns = townsSaid(packs, said), named = {for (final p in towns) p.id};
  final general = notes ?? GuideNotes.instance;
  // "Is alcohol allowed in Gujarat": no guide of it here, but what holds all over India may say it.
  if (named.isEmpty && namesElsewhere(said, packs)) {
    final found = await general.find(said, only: const {everywhere}, most: most);
    return found != null && found.sure ? found : GuideFound.nothing;
  }
  final at = await host.position(), view = await host.trip();
  final to = [
    if (view != null)
      for (final i in tripAsked('', view.plan, host.now()))
        if (i.to ?? i.place case TripSpot(:final lat?, :final lng?)) (lat: lat, lng: lng),
  ];
  final place = placeSaid(packs, said)?.place;
  return general.find(
    said,
    only: named,
    here: {if (at != null) for (final p in packs) if (p.covers(at.lat, at.lng, marginKm: 5)) p.id},
    ahead: {for (final t in to) for (final p in packs) if (p.covers(t.lat, t.lng, marginKm: 5)) p.id},
    // The same sight may stand in the guide of its town and in that of the city beside it.
    places: {
      if (place != null)
        for (final p in packs)
          for (final x in p.places)
            if (x.name.toLowerCase() == place.name.toLowerCase()) x.id,
    },
    // "Shimla to Kufri": the way from Delhi is not what they asked.
    beside: towns.length < 2 ? null : (text) => _from.allMatches(text).isNotEmpty && _from.allMatches(text).every((m) => townsSaid(towns, m[1]!).isEmpty),
    most: most,
  );
}

final _from = RegExp(r'\bfrom ([A-Z][a-z]+(?: [A-Z][a-z]+)?)');

final _digits = RegExp(r'\d+(?:[.,:]\d+)*');

String _western(String s) => s.replaceAllMapped(RegExp('[०-९]'), (m) => '${m[0]!.codeUnitAt(0) - 0x966}');

String _plain(String number) => number.replaceAll(',', '').replaceAll('.', ':').replaceFirst(RegExp(r':0+$'), '').replaceFirst(RegExp(r'^0+(?=\d)'), '');

const _asWords = {
  'two': '2', 'three': '3', 'four': '4', 'five': '5', 'six': '6', 'seven': '7', 'eight': '8', 'nine': '9', 'ten': '10', 'eleven': '11', //
  'twelve': '12', 'fifteen': '15', 'twenty': '20', 'thirty': '30', 'forty': '40', 'fifty': '50', 'sixty': '60', 'hundred': '100',
};
final _numberWord = RegExp('\\b(?:${_asWords.keys.join('|')})\\b', caseSensitive: false);

/// Whether every number in [sentence] stands in [notes] or in the question, in figures or in words: a small model likes to write a price or
/// an hour of its own, and makes "two rupees" of twenty.
bool numbersFrom(String sentence, String notes) {
  sentence = _western(sentence);
  notes = _western(notes);
  final inWords = {for (final m in _numberWord.allMatches(notes)) _asWords[m[0]!.toLowerCase()]!};
  final figures = {for (final m in _digits.allMatches(notes)) _plain(m[0]!)};
  if (!_numberWord.allMatches(sentence).map((m) => _asWords[m[0]!.toLowerCase()]!).every((n) => inWords.contains(n) || figures.contains(n))) return false;
  final known = {...figures, ...inWords};
  return _digits.allMatches(sentence).every((m) {
    final n = _plain(m[0]!);
    // "1." and "2." of a list are no facts.
    return known.contains(n) || (n.length == 1 && RegExp('^\\s*${RegExp.escape(m[0]!)}[.)]').hasMatch(sentence));
  });
}

/// The same word or few letters over and over: a small model that has lost its way writes nothing else any more.
final _stuck = RegExp(r'(\S{2,24}?[\s\-,/]*)\1{4,}$');

/// Words of a question that ask and do not name what it is about.
const asking = {
  'about', 'after', 'again', 'all', 'allowed', 'also', 'always', 'and', 'any', 'are', 'around', 'away', 'back', 'before', 'best', 'big', 'bring', 'but', //
  'can', 'carry', 'charge', 'charges', 'cheap', 'cheapest', 'check', 'close', 'closed', 'come', 'comes', 'coming', 'cost', 'costs', 'could', 'day', 'days',
  'did', 'distance', 'does', 'doing', 'done', 'down', 'during', 'each', 'easily', 'enough', 'entry', 'every', 'exist', 'famous', 'far', 'fee', 'fees', 'find',
  'for', 'free', 'from', 'get', 'gets', 'getting', 'give', 'goes', 'going', 'good', 'great', 'had', 'has', 'have', 'having', 'here', 'high', 'hours', 'how',
  'into', 'its', 'just', 'kind', 'know', 'leave', 'like', 'live', 'long', 'look', 'made', 'make', 'many', 'minutes', 'more', 'most', 'much', 'must', 'near',
  'nearby', 'nearest', 'need', 'needed', 'next', 'number', 'off', 'old', 'open', 'opens', 'other', 'our', 'over', 'people', 'place', 'places', 'please',
  'possible', 'price', 'prices', 'reach', 'really', 'right', 'safe', 'say', 'says', 'see', 'seen', 'should', 'some', 'somewhere', 'spend', 'start', 'still',
  'stop', 'take', 'taken', 'takes', 'taking', 'tall', 'tell', 'than', 'that', 'the', 'their', 'them', 'then', 'there', 'these', 'they', 'thing', 'things',
  'this', 'those', 'time', 'times', 'timing', 'timings', 'today', 'tomorrow', 'tour', 'town', 'trip', 'type', 'under', 'until', 'use', 'used', 'using', 'very',
  'visit', 'visiting', 'visitor', 'walk', 'want', 'was', 'way', 'week', 'well', 'were', 'what', 'when', 'where', 'which', 'while', 'who', 'whom', 'whose',
  'why', 'will', 'with', 'within', 'without', 'worth', 'would', 'yes', 'you', 'your',
};
final _latin = RegExp('[a-z]+');

/// What an English [question] is about and [notes] never mention ("wifi", "dog"): whatever is claimed about it has been made up.
Set<String> notInNotes(String question, String notes) {
  final have = {for (final m in _latin.allMatches(notes.toLowerCase().replaceAll('-', ''))) m[0]!};
  return {
    for (final m in _latin.allMatches(question.toLowerCase().replaceAll('-', '')))
      if (m[0] case final w? when w.length > 2 && !asking.contains(w) && !have.any((h) => h.startsWith(w.substring(0, w.length.clamp(0, 4))))) w,
  };
}

final _denies = RegExp(r"\b(?:no|not|never|none|cannot|nothing)\b|n['’]t\b", caseSensitive: false);

/// The head a note stands under ("Shimla, Tickets:"), which a small model copies along.
final _head = RegExp(r'^\s*(?:[-*•]\s*)?([^:\n]{3,80}):\s+');

final _name = RegExp(r"(?<=[a-z0-9,;'’)] )([A-Z][a-z'’]{3,})");
final _joints = [
  RegExp('(?:[,;]| before| after| and| but| while| where| which| who| because| so) '),
  RegExp('(?: with| by| including| such as| like| from| in| at) '),
];
const _anyName = {'india', 'indian', 'indians', 'rupee', 'rupees', 'hindi', 'english', 'marathi', 'please', 'check', 'none'};

/// [sentence] up to the first name [known] (lower case) does not hold: "built in 1160 and sacked by the Portuguese" ends with 1160. Empty
/// when nothing worth saying is left.
String namesFrom(String sentence, String known) {
  final own = _name.allMatches(sentence).where((m) => !_anyName.contains(m[1]!.toLowerCase()) && !known.contains(m[1]!.toLowerCase().substring(0, m[1]!.length.clamp(0, 5)))).firstOrNull;
  if (own == null) return sentence;
  final head = sentence.substring(0, own.start);
  for (final joint in _joints) {
    final at = joint.allMatches(head).lastOrNull?.start;
    if (at != null && head.substring(0, at).trim().split(' ').length > 5) return '${head.substring(0, at).trimRight()}. ';
  }
  return '';
}

/// "Udaipur?", "These two fit your budget:": says something only together with what follows.
final _leadsOn = RegExp(r'[:?][*_\s]*$');

/// The answer sentence by sentence, without those that hold a number the [notes] do not or claim something about what they never mention
/// ([strange], from [notInNotes]). What was shown never changes, so a sentence waits until it is whole; at the speed this is used for that is
/// the blink of an eye.
Stream<String> onlyFromNotes(Stream<String> pieces, String notes, {Set<String> strange = const {}}) async* {
  final claims = strange.isEmpty ? null : RegExp('\\b(?:${strange.join('|')})');
  final under = notes.toLowerCase();
  String? kept(String sentence) {
    if (!numbersFrom(sentence, notes)) return null;
    if (claims != null && claims.hasMatch(sentence.toLowerCase().replaceAll('-', '')) && !_denies.hasMatch(sentence)) return null;
    final head = _head.firstMatch(sentence);
    final said = namesFrom(head != null && under.contains('- ${head[1]!.toLowerCase()}:') ? sentence.substring(head.end) : sentence, under);
    return said.isEmpty ? null : said;
  }

  var held = '', waiting = '';
  // One that only leads on waits for the next; when all behind it is left out, it is too.
  String? whole(String s) {
    final all = '$waiting$s';
    waiting = _leadsOn.hasMatch(s) ? all : '';
    return waiting.isEmpty ? all : null;
  }

  final end = RegExp(r'(?<=[.!?।])\s+(?=\S)|\n+');
  await for (final p in pieces) {
    held += p;
    if (_stuck.hasMatch(held)) return;
    while (true) {
      // "Rs. 50" and "9 a.m. to 5" are not the end of a sentence.
      final m = end.allMatches(held).where((m) => !RegExp(r'(?:\bRs|\bSt|\bMt|\bNo|\bDr|\b[ap]\.m|^\s*\d+)\.$', caseSensitive: false).hasMatch(held.substring(0, m.start))).firstOrNull;
      if (m == null) break;
      final sentence = held.substring(0, m.end);
      held = held.substring(m.end);
      if (kept(sentence) case final s?) {
        if (whole(s) case final all?) yield all;
      }
    }
  }
  if (held.trim().isNotEmpty) {
    if (kept(held) case final s?) {
      if (whole(s) case final all?) yield all;
    }
  }
}
