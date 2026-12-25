// lib/features/ai/assistant/guide_topics.dart
//
// "Is Shimla cold in December", "what should I pack", "how do I get around": the part of the guide on the phone that is about it, as its key
// points and the sentence that fits best. Of the town they name, else of the one they are in, else of those their trip comes to.
import '../../guide/city_pack.dart';
import 'assistant_tool_data.dart' show LatLng;

RegExp _words(String any) => RegExp('(?:^|[^\\p{L}\\p{M}])(?:$any)(?:\$|[^\\p{L}\\p{M}])', caseSensitive: false, unicode: true);

/// The slug of a guide's section, and the words that ask for it. The first that fits counts; "pack" is gathered from all sections.
final _topics = <(String, RegExp)>[
  ('pack', _words(r'pack(?:ing)?|wear|clothe?s|jackets?|sweaters?|umbrella|raincoat|kapde|pehn\w*|कपड़े|कपडे')),
  (
    'when_to_go',
    _words(
      r'weather|temperature|climate|cold|chilly|hot|rain(?:s|y|ing)?|season|winter|summer|monsoon|best (?:time|month)|mausam|thandi?|sardi|garmi|baa?rish|'
      r'मौसम|ठंड|ठंडा|सर्दी|गर्मी|बारिश|हवामान|थंडी|पाऊस',
    ),
  ),
  ('getting_there', _words(r'how .{0,14}(?:reach|get to|go to)|reach|kaise (?:jaye|jaaye|jau|jaun|jana|pahunch\w*)|pahunch\w*|कैसे (?:जाएँ|जाएं|जाऊँ|पहुँचें|पहुंचें)')),
  ('getting_around', _words(r'get(?:ting)? around|autos?|auto ?rickshaws?|taxis?|cabs?|local (?:bus|transport)|rent|scooty|scooters?|bikes?|ऑटो|टैक्सी')),
  ('food', _words(r'food|eat|dish(?:es)?|cuisine|restaurants?|breakfast|lunch|dinner|snacks?|khana|khane|khaye|jevan|खाना|खाने|जेवण')),
  ('shopping', _words(r'shopping|buy|souvenirs?|kharid\w*|खरीद\w*')),
  ('safety', _words(r'scams?|cheat\w*|fraud|careful|avoid|thagi|dhokha|ठगी|धोखा')),
  ('etiquette', _words(r'etiquette|customs?|dress code|manners')),
  ('practical', _words(r'atms?|cash|upi|sim|network|wifi|signal')),
  ('top_sights', _words(r'(?:what|which places) .{0,14}(?:see|visit)|places|sight ?seeing|sights|attractions|things to do|ghum\w*|dekh\w*|घूमने|देखने')),
];

/// What a guide calls it.
const _same = {
  'cold': ['cold', 'chilly', 'cool'],
  'thand': ['cold', 'chilly', 'cool'],
  'thandi': ['cold', 'chilly', 'cool'],
  'sardi': ['winter', 'cold'],
  'hot': ['hot', 'summer'],
  'garmi': ['hot', 'summer'],
  'rain': ['rain', 'monsoon'],
  'rainy': ['rain', 'monsoon'],
  'barish': ['rain', 'monsoon'],
  'baarish': ['rain', 'monsoon'],
};

final _toWear = RegExp(r'\b(?:cloth\w*|jackets?|sweaters?|umbrellas?|raincoats?|shoes|sunscreen|layers|woollens?)\b', caseSensitive: false);

/// When something was read, which says nothing about the place itself.
final _asSeen = RegExp(r',?\s*\(?\b(?:when |as |last )?(?:noted|seen)(?: in)? (?:\d+ )?[A-Z][a-z]+ \d{4}\)?');

/// "Food in Hyderabad" is not answered with the food of where they stand: a place after such a word that no guide here knows.
final _where = RegExp(r'\b(?:in|of|to|at|near|reach|visit)\s+(?:the\s+)?([a-z]{3,})\W*$', caseSensitive: false);
final _general = _words(
  r'here|there|this|town|city|area|place|india|general|day|today|tonight|tomorrow|morning|afternoon|evening|night|hills?|mountains?|temples?|advance|cash|'
  r'january|february|march|april|may|june|july|august|september|october|november|december|winter|summer|monsoon|rain|season|see|visit|eat|do|buy|wear|pack|carry|avoid',
);

const _signs = {
  'अ': 'a', 'आ': 'a', 'इ': 'i', 'ई': 'i', 'उ': 'u', 'ऊ': 'u', 'ए': 'e', 'ऐ': 'ai', 'ओ': 'o', 'औ': 'au', 'ऑ': 'o', 'ऋ': 'ri', //
  'ा': 'a', 'ि': 'i', 'ी': 'i', 'ु': 'u', 'ू': 'u', 'े': 'e', 'ै': 'ai', 'ो': 'o', 'ौ': 'au', 'ॉ': 'o', 'ृ': 'ri', '्': '', 'ं': 'n', 'ँ': 'n',
};
const _letters = {
  'क': 'k', 'ख': 'kh', 'ग': 'g', 'घ': 'gh', 'ङ': 'n', 'च': 'ch', 'छ': 'chh', 'ज': 'j', 'झ': 'jh', 'ञ': 'n', 'ट': 't', 'ठ': 'th', 'ड': 'd', //
  'ढ': 'dh', 'ण': 'n', 'त': 't', 'थ': 'th', 'द': 'd', 'ध': 'dh', 'न': 'n', 'प': 'p', 'फ': 'ph', 'ब': 'b', 'भ': 'bh', 'म': 'm', 'य': 'y', //
  'र': 'r', 'ल': 'l', 'ळ': 'l', 'व': 'v', 'श': 'sh', 'ष': 'sh', 'स': 's', 'ह': 'h',
};
final _hindi = RegExp(r'[\u0900-\u097F]');

/// What Marathi hangs on to a name: "in Pune", "to Pune", "of Pune".
final _hung = RegExp(r'(?:मधील|मध्ये|मधून|पासून|जवळ|च्या|हून|ला|चा|ची|चे)$');

/// A name in Hindi or Marathi in Latin letters, as it is said: "मैसूर" is "maisur".
String _latin(String word) {
  if (!_hindi.hasMatch(word)) return word;
  final out = StringBuffer(), c = word.replaceFirst(_hung, '').split('');
  for (var i = 0; i < c.length; i++) {
    if (_letters[c[i]] case final l?) {
      out.write(l);
      // The vowel within, which is written nowhere and not said at the end.
      if (i + 1 < c.length && !_signs.containsKey(c[i + 1])) out.write('a');
      if (i + 1 < c.length && const {'ं', 'ँ'}.contains(c[i + 1])) out.write('a');
    } else {
      out.write(_signs[c[i]] ?? '');
    }
  }
  return out.toString();
}

/// A name is written in many ways (ee and i, in one word or in two): how it sounds, and for long names its consonants.
String _sound(String name) => name
    .toLowerCase()
    .replaceAll(RegExp(r'\(.*?\)|[^\p{L}\p{M}]', unicode: true), '')
    .replaceAll('ee', 'i')
    .replaceAll('oo', 'u')
    .replaceAll('w', 'v')
    .replaceAll('y', 'i')
    .replaceAllMapped(RegExp(r'(.)\1+'), (m) => m[1]!);
String _bones(String sound) => sound.replaceAll(RegExp('[aeiouy]'), '');

/// The guides of the towns they name.
List<CityPack> townsSaid(List<CityPack> packs, String said) {
  final raw = said.split(RegExp(r'[^\p{L}\p{M}]+', unicode: true)).where((w) => w.isNotEmpty), words = [for (final w in raw) _latin(w)];
  final sounds = {
    for (var i = 0; i < words.length; i++)
      for (var n = 1; n <= 3 && i + n <= words.length; n++) _sound(words.sublist(i, i + n).join()),
  };
  final bones = {
    for (final s in sounds)
      if (_bones(s).length > 5) _bones(s),
    // Vowels are written another way in Hindi: "maisur" for "mysuru".
    for (final w in raw)
      if (_hindi.hasMatch(w) && _bones(_sound(_latin(w))).length > 2) _bones(_sound(_latin(w))),
  };
  return [
    for (final p in packs)
      if ([p.name, ...p.aliases].map(_sound).any((n) => n.length > 2 && (sounds.contains(n) || bones.contains(_bones(n))))) p,
  ];
}

/// It names a place after "in" or "reach" that no guide here has: "how do I reach Goa".
bool namesElsewhere(String said, List<CityPack> packs) {
  final where = _where.firstMatch(said)?[1];
  if (where == null || _general.hasMatch(where)) return false;
  final sound = _sound(where), low = where.toLowerCase();
  for (final p in packs) {
    for (final n in [p.name, ...p.aliases, for (final pl in p.places) pl.name]) {
      // "in Cubbon", but not "to Goa" because of a goat farm.
      if (n.toLowerCase().split(RegExp('[^a-z]+')).any((w) => w == low || (low.length > 4 && w.startsWith(low)))) return false;
    }
    if ([p.name, ...p.aliases, for (final pl in p.places) if (pl.about != null) pl.name].any((n) => n.split(' ').any((w) => _sound(w) == sound))) return false;
  }
  return true;
}

/// Null when it is about nothing a guide has a part for, or no guide here has it. [ahead]: where the coming days of their trip are.
String? guideTopic(String said, List<CityPack> packs, {LatLng? at, List<LatLng> ahead = const []}) {
  final topic = _topics.where((t) => t.$2.hasMatch(said)).firstOrNull?.$1;
  if (topic == null) return null;
  final named = townsSaid(packs, said);
  if (named.isEmpty && namesElsewhere(said, packs)) return null;
  // The guide that tells most stands for a town and the villages around it.
  List<CityPack> of(LatLng p) => [
    for (final g in packs)
      if (g.covers(p.lat, p.lng, marginKm: 5)) g,
  ]..sort((a, b) => b.sections.length.compareTo(a.sections.length));
  final here = at == null ? const <CityPack>[] : of(at);
  final coming = {for (final p in ahead) ?of(p).firstOrNull};
  // What to take is for where they are going; all else for where they are.
  final towns = named.isNotEmpty ? named : topic == 'pack' ? [...coming, ...here] : [...here, ...coming];
  if (topic == 'pack') return _toPack(towns, said);
  for (final g in towns) {
    final part = g.sections.where((s) => s.slug == topic).firstOrNull;
    if (part == null) continue;
    final asked = _asked(said, {for (final n in [g.name, ...g.aliases]) ...n.toLowerCase().split(' ')});
    final best = _sentence(part.paragraphs, asked);
    final points = [for (final (n, p) in part.points.indexed) (_hits(p.text, asked), n, p.text.replaceAll(_asSeen, '').trim())]
      ..sort((a, b) => a.$1 != b.$1 ? b.$1.compareTo(a.$1) : a.$2.compareTo(b.$2));
    // Money, network and manners are one part each: without a word of what they ask it is about something else.
    if (const {'practical', 'etiquette'}.contains(topic) && best == null && (points.isEmpty || points.first.$1 == 0)) continue;
    return [
      if (named.isEmpty && !here.contains(g)) '_The guide says nothing on this for here. For your next stop:_',
      '**${g.name}: ${part.title.toLowerCase()}**',
      ?best,
      [for (final (_, _, text) in points.take(best == null ? 4 : 3)) '- $text'].join('\n'),
    ].join('\n\n');
  }
  return null;
}

String? _toPack(List<CityPack> towns, String said) {
  final parts = <String>[];
  for (final g in towns) {
    final told = <String>{
      for (final s in g.sections)
        for (final p in s.points)
          if (_toWear.hasMatch(p.text)) p.text,
      for (final e in g.essentials)
        for (final p in e.points)
          if (_toWear.hasMatch(p.text)) p.text,
    };
    if (told.isEmpty) continue;
    parts.add('**${g.name}**\n\n${told.take(3).map((t) => '- $t').join('\n')}');
    if (parts.length == 2) break;
  }
  return parts.isEmpty ? null : ['For where you are going:', ...parts].skip(towns.length == 1 ? 1 : 0).join('\n\n');
}

const _little = {'the', 'how', 'what', 'when', 'and', 'for', 'should', 'can', 'there', 'place', 'time', 'best', 'here', 'need', 'much', 'will', 'does', 'this'};

/// What they ask about, each word with what a guide calls it.
List<List<String>> _asked(String said, Set<String> names) => [
  for (final w in said.toLowerCase().split(RegExp('[^a-z]+')))
    if (w.length > 2 && !names.contains(w) && !_little.contains(w)) _same[w] ?? [w],
];

int _hits(String text, List<List<String>> asked) {
  final low = text.toLowerCase();
  return asked.where((w) => w.any((x) => RegExp('\\b$x').hasMatch(low))).length;
}

/// The one sentence that holds most of what they ask, when it holds any of it.
String? _sentence(List<String> paragraphs, List<List<String>> asked) {
  String? best;
  var most = 0;
  for (final p in paragraphs) {
    for (final raw in cleanGuideText(p.replaceAll(_asSeen, '')).split(RegExp(r'(?<=[.!?])\s+(?=[A-Z0-9])'))) {
      final s = raw.trim();
      if (s.length < 20 || s.length > 260) continue;
      final n = _hits(s, asked);
      if (n > most) (best, most) = (s, n);
    }
  }
  return best;
}
