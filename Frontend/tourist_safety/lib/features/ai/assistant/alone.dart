// lib/features/ai/assistant/alone.dart
//
// What the phone answers by itself, with no internet: somebody in danger, help nearby, the trip, how safe it is here, and what the guide
// on the phone says. At once, from what is on the phone and never made up. Our own Reader says what is asked, in every language of the
// app; while it is not on the phone, a few words do.
import 'package:flutter_edge_ai/flutter_edge_ai.dart' show FunctionCallResponse;

import '../../near/near.dart';
import '../../reminders/remind_on_phone.dart' show madeHere, remindHint;
import '../../trips/trip_plan.dart';
import '../reader/phone_reader.dart';
import 'assistant_tool_data.dart';
import 'assistant_tools.dart';
import 'chat_v2.dart' show ChatAction, urgentButtons;
import 'static_answers.dart';

typedef Alone = ({String text, List<Map<String, Object?>> cards, List<ChatAction> actions});

/// The same words as the server's (intel/chat/route.py EMERGENCY).
final _danger = RegExp(
  r"\b(?:help me|please help|madad(?: karo| kijiye| chahiye)?)\b(?=\s*(?:$|[!.,]|now\b|quick|fast\b|someone|somebody|i'?m\b|i am\b|he\b|they\b))|"
  r"^\W*(?:help|sos)\W*$|\b(?:save me|bachao|kidnapp?(?:ed|ing)|mugged|molest\w*|can'?t breathe|heart attack|unconscious|bleeding|"
  r"being followed|stalking me|(?:is|are|'s) following (?:me|us)|got robbed|(?:was|were|been|just) robbed|robbed (?:me|us)|"
  r'harass(?:ed|ing)|assault(?:ed)?|(?:being|been|was|were|got|under) attack(?:ed)?|attack(?:ed|ing) (?:me|us|him|her|my))\b|'
  r'\bemergency\b(?!\s+(?:contacts?|numbers?|profile|exits?|fund|kit|card|list|info))|\baccident\b(?![- ]prone)|बचाओ|मदद करो',
  caseSensitive: false,
);
final _hurt = RegExp(
  r"\b(?:hospital|doctor|hurt|injur\w*|bleed\w*|accident|unconscious|breathe|heart|ill|sick|faint\w*|chest|snake|burn\w*)\b|अस्पताल|डॉक्टर|खून|चोट|बीमार",
  caseSensitive: false,
);
final _around = RegExp(
  r'\b(?:near(?:est|by)?|closest|close by|around (?:here|me)|where (?:can|do) (?:i|we)|where is (?:a|an|the|any)|find (?:me )?an?|paas|nazdeek|kahan|kaha|'
  r'chahiye)\b|पास|नज़दीक|नजदीक|कहाँ|कहां',
  caseSensitive: false,
);
final _trip = RegExp(
  r"\b(?:my|our|next) (?:trip|train|bus|flight|ticket|plan|hotel|booking|seat|pnr)\b|\bwhat'?s next\b|\bwhat is next\b|\bplan for (?:today|tomorrow)\b",
  caseSensitive: false,
);
final _safe = RegExp(
  r'\b(?:is it|is this|am i|are we|how) safe\b|\bsafety score\b|\bsafe (?:here|now)\b|\bsurakshit\b|सुरक्षित',
  caseSensitive: false,
);

const _inHindi = {
  'अस्पताल': NearKind.hospital,
  'डॉक्टर': NearKind.clinic,
  'दवा': NearKind.pharmacy,
  'मेडिकल': NearKind.pharmacy,
  'पुलिस': NearKind.police,
  'शौचालय': NearKind.toilets,
  'टॉयलेट': NearKind.toilets,
  'एटीएम': NearKind.atm,
  'पेट्रोल': NearKind.fuel,
  'स्टेशन': NearKind.station,
};

/// The kinds a few words name, when the Reader is not here.
NearKind? kindSaid(String said) {
  final words = said.toLowerCase().split(RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true)).toSet();
  for (final MapEntry(:key, value: kind) in _inHindi.entries) {
    if (said.contains(key)) return kind;
  }
  NearKind? best;
  var most = 0;
  for (final k in NearKind.values) {
    // "help desk" is not "help".
    final n = {...k.label.toLowerCase().split(RegExp('[^a-z]+')), ...k.words.split(' ')}
        .where((w) => w.length > 2 && !const {'help', 'desk', 'room', 'see', 'park'}.contains(w))
        .where((w) => words.contains(w) || words.contains('${w}s'))
        .length;
    if (n > most) (best, most) = (k, n);
  }
  return best;
}

String _by(String language, String en, String hi, String hinglish) => switch (language) {
  'hi' => hi,
  'hi-Latn' => hinglish,
  _ => en,
};

/// The words of an emergency, or our own Reader sees one, in any language.
Future<bool> soundsLikeDanger(String said, {(String, String)? before}) async =>
    _danger.hasMatch(said) || ((await PhoneReader.instance.read(said, before: before))?.inDanger ?? false);

/// Null when this is nothing the phone knows. [hasModel]: an offline model can write the rest, and does it better than a list; only what
/// must not wait is said here then. [before]: their last question and the answer to it.
Future<Alone?> answerAlone(
  String said, {
  String language = 'en',
  bool hasModel = false,
  (String, String)? before,
  AssistantTools tools = const AssistantTools(),
  PhoneReader? reader,
}) async {
  final r = await (reader ?? PhoneReader.instance).read(said, before: before);
  if (_danger.hasMatch(said) || (r?.inDanger ?? false)) return _urgent(said, language, tools);
  // Where the Reader is not sure, or not here, the words decide.
  final what = r?.what;
  if (what == 'near' || what == null && _around.hasMatch(said)) {
    // It knows the kind in every language, but was taught before these two were added.
    final told = kindSaid(said), kind = told == NearKind.view || told == NearKind.market ? told : NearKind.of(r?.kind) ?? told;
    if (kind != null) return _near(kind, language, hasModel, tools);
  }
  if (hasModel) return null;
  if (what == 'trip' || what == null && _trip.hasMatch(said)) return _tripNow(language, tools);
  if (what == 'safety' || what == null && _safe.hasMatch(said)) return _safeHere(language, tools);
  // The numbers to call and how to set a reminder are said by the router.
  if (StaticAnswers.match(said) != null || remindHint(said) != null) return null;
  return what == null || const {'fact', 'idea', 'plan', 'near', 'way'}.contains(what) ? _guide(said, language, tools) : null;
}

/// The first thing to do, in their own script; Hindi has all of it.
const _call112 = {
  'bn': 'এখনই 112 নম্বরে ফোন করুন।',
  'pa': 'ਹੁਣੇ 112 ਤੇ ਫ਼ੋਨ ਕਰੋ।',
  'gu': 'હમણાં જ 112 પર ફોન કરો.',
  'or': 'ଏବେ ହିଁ 112 କୁ ଫୋନ୍ କରନ୍ତୁ।',
  'ta': 'உடனே 112-ஐ அழையுங்கள்.',
  'te': 'వెంటనే 112 కి ఫోన్ చేయండి.',
  'kn': 'ಈಗಲೇ 112 ಗೆ ಕರೆ ಮಾಡಿ.',
  'ml': 'ഉടൻ 112-ൽ വിളിക്കുക.',
  'ur': 'ابھی 112 پر کال کریں۔',
};

Future<Alone> _urgent(String said, String language, AssistantTools tools) async {
  final hurt = _hurt.hasMatch(said), kinds = hurt ? const [NearKind.hospital, NearKind.police] : const [NearKind.police, NearKind.hospital];
  final at = await tools.host.position();
  return (
    text: _by(
      language,
      '**${_call112[language] ?? 'Call 112 now.'}** It reaches the police, an ambulance and the fire brigade from any phone.\n\n'
          'Go where other people are, if you can. **SOS** alerts your contacts and, without internet, nearby phones running Saarthi.',
      '**अभी 112 पर कॉल करें।** इससे पुलिस, एम्बुलेंस और फायर ब्रिगेड, किसी भी फ़ोन से मिलती है।\n\n'
          'हो सके तो वहाँ जाएँ जहाँ और लोग हों। **SOS** आपके संपर्कों को और, बिना इंटरनेट के, पास के Saarthi वाले फ़ोनों को ख़बर देता है।',
      '**Abhi 112 par call kijiye.** Isse police, ambulance aur fire brigade, kisi bhi phone se milti hai.\n\n'
          'Ho sake to wahan jaiye jahan aur log hon. **SOS** aapke contacts ko aur, bina internet ke, paas ke Saarthi wale phones ko khabar deta hai.',
    ),
    cards: [
      if (at != null)
        for (final k in kinds)
          if (await _found(k, at) case final f? when f.places.isNotEmpty) nearCard(k, f.places.take(2).toList()),
    ],
    actions: urgentButtons,
  );
}

Future<NearFound?> _found(NearKind kind, LatLng at) async {
  try {
    return await NearApi.instance.find(kind, at.lat, at.lng, limit: 6);
  } on NearException {
    return null;
  }
}

/// The list the server would send, made here.
Map<String, Object?> nearCard(NearKind kind, List<NearPlace> places) => {
  'type': 'place_list',
  'v': 1,
  'id': 'phone-near-${kind.id}',
  'title': kind.label,
  'kind': kind.id,
  'items': [
    for (final p in places)
      {'name': p.name, 'lat': p.lat, 'lng': p.lng, 'distance_m': ?p.metres, 'hours': ?p.hours, 'phone': ?p.phone, if (p.emergency) 'emergency': true},
  ],
  'fallback': '${kind.label}: ${places.map((p) => p.name).join(', ')}',
  madeHere: true,
};

Future<Alone?> _near(NearKind kind, String language, bool hasModel, AssistantTools tools) async {
  final at = await tools.host.position();
  if (at == null) {
    return hasModel
        ? null
        : _only(
            _by(
              language,
              'Your phone does not know where it is yet. Turn on Location and ask again; the search itself works without internet.',
              'आपके फ़ोन को अभी अपनी जगह नहीं पता। Location चालू करें और फिर पूछें; खोज बिना इंटरनेट के भी चलती है।',
              'Aapke phone ko abhi apni jagah nahi pata. Location on kijiye aur phir poochiye; khoj bina internet ke bhi chalti hai.',
            ),
          );
  }
  final found = await _found(kind, at);
  if (found == null || found.places.isEmpty) {
    if (hasModel) return null;
    // Only what is said here is on the phone; the rest of the world is not.
    return _only(
      _by(
        language,
        found == null
            ? 'I cannot look for this without internet here (${kind.label}). With the city guide on the phone, hospitals, police, '
                  'medical shops, ATMs, toilets, petrol and stations are found offline too.'
            : 'The guide on this phone knows none near you (${kind.label}). With internet I can look further.',
        found == null
            ? 'बिना इंटरनेट के मैं यहाँ यह नहीं ढूँढ सकता (${kind.label})। शहर की गाइड फ़ोन में हो तो अस्पताल, पुलिस, दवा की दुकान, ATM, शौचालय, पेट्रोल और स्टेशन ऑफ़लाइन भी मिलते हैं।'
            : 'इस फ़ोन की गाइड में आपके पास ऐसा कुछ नहीं है (${kind.label})। इंटरनेट मिलने पर मैं और दूर तक देख सकता हूँ।',
        found == null
            ? 'Bina internet ke main yahan yeh nahi dhoondh sakta (${kind.label}). City guide phone mein ho to hospital, police, medical shop, '
                  'ATM, toilet, petrol aur station offline bhi milte hain.'
            : 'Is phone ki guide mein aapke paas aisa kuch nahi hai (${kind.label}). Internet milne par main aur door tak dekh sakta hoon.',
      ),
    );
  }
  final first = found.places.first, far = first.metres == null ? null : metresText(first.metres!), near = (first.metres ?? 1 << 30) <= onFootMetres;
  final from = found.source == NearSource.guide;
  return (
    text: [
      _by(
        language,
        '${near ? '' : 'None is a walk away. '}**${first.name}** is the nearest${far == null ? '' : ', $far away'}.',
        '${near ? '' : 'पैदल दूरी पर कोई नहीं है। '}सबसे पास **${first.name}** है${far == null ? '' : ', $far दूर'}।',
        '${near ? '' : 'Paidal doori par koi nahi hai. '}Sabse paas **${first.name}** hai${far == null ? '' : ', $far door'}.',
      ),
      if (first.emergency && kind == NearKind.hospital)
        _by(language, 'It has an emergency ward.', 'वहाँ इमरजेंसी वार्ड है।', 'Wahan emergency ward hai.'),
      if (from)
        _by(
          language,
          'This is from the guide on your phone, so opening hours may have changed.',
          'यह आपके फ़ोन की गाइड से है, खुलने का समय बदला हो सकता है।',
          'Yeh aapke phone ki guide se hai, khulne ka samay badla ho sakta hai.',
        ),
    ].join(' '),
    cards: [nearCard(kind, found.places)],
    actions: const <ChatAction>[],
  );
}

Alone _only(String text) => (text: text, cards: const [], actions: const []);

Future<Alone?> _tripNow(String language, AssistantTools tools) async {
  final view = await tools.host.trip(), now = tools.host.now();
  if (view == null || view.plan.items.isEmpty) return null;
  // The step with "Open trip" under it, as the offline model shows it.
  await tools.runShown(const FunctionCallResponse(name: 'get_my_trip', args: {}));
  final next = tripNext(view.plan, now), later = tripAhead(view.plan, now).where((i) => hasClock(i.start) && i != next?.item).take(4);
  if (next == null && later.isEmpty) return null;
  return _only(
    [
      if (next != null) ...[
        '**${next.item.label}**, ${whenText(next.item.start)}',
        if (next.item.from?.name case final a?)
          if (next.item.to?.name case final b?) '\n${_by(language, 'From $a to $b', '$a से $b', '$a se $b')}',
        if (next.item.seat case final s? when s.isNotEmpty) '\n${_by(language, 'Seat $s', 'सीट $s', 'Seat $s')}',
      ],
      if (later.isNotEmpty) ...[
        '',
        _by(language, 'After that:', 'उसके बाद:', 'Uske baad:'),
        '',
        for (final i in later) '- ${whenText(i.start)}: ${i.label}',
      ],
      '',
      _by(
        language,
        '_From the plan kept on your phone. Delays are not known without internet._',
        '_आपके फ़ोन में रखी योजना से। देरी का पता बिना इंटरनेट के नहीं चलता।_',
        '_Aapke phone mein rakhe plan se. Deri ka pata bina internet ke nahi chalta._',
      ),
    ].join('\n').trim(),
  );
}

Future<Alone?> _safeHere(String language, AssistantTools tools) async {
  final s = await tools.host.score();
  if (s == null) return null;
  await tools.runShown(const FunctionCallResponse(name: 'safety_here', args: {}));
  final where = s.areaName;
  return _only(
    [
      _by(
        language,
        '**${s.score} of 100** ${where == null || where.isEmpty ? 'here' : 'in $where'}: ${s.risk.toLowerCase()} risk.',
        '${where == null || where.isEmpty ? 'यहाँ' : where}: **100 में से ${s.score}** (${s.risk})।',
        '${where == null || where.isEmpty ? 'Yahan' : where}: **100 mein se ${s.score}** (${s.risk}).',
      ),
      for (final reason in s.reasons.take(3)) '- $reason',
    ].join('\n'),
  );
}

/// The passages that hold at least half of the words that matter: one shared word is not an answer.
List<String> _close(String said, List<String> passages) {
  final words = said.toLowerCase().split(RegExp('[^a-z]+')).where((w) => w.length > 2 && !_empty.contains(w)).toSet();
  if (words.isEmpty) return const [];
  bool has(String p, String w) => p.contains(w.endsWith('s') ? w.substring(0, w.length - 1) : w);
  return [
    for (final p in passages)
      if (words.where((w) => has(p.toLowerCase(), w)).length * 2 >= words.length) p,
  ].take(2).toList();
}

/// Words that say nothing about what is asked.
final _empty =
    'what when where which who whom why how tell about there here should could would please know with this that does have some near want the and '
            'for are was were can you your our any all not from into out get got has had did will much many long take time best good there is'
        .split(' ')
        .toSet();

/// What the guide on the phone says, in its own words. It is written in English.
Future<Alone?> _guide(String said, String language, AssistantTools tools) async {
  final place = placeSaid(await tools.host.packs(), said)?.place;
  final hits = place?.about == null ? _close(said, await tools.host.searchGuide(said)) : [place!.about!];
  if (hits.isEmpty) return null;
  return _only(
    [
      _by(
        language,
        'Without internet I can only read from the guide on your phone. The closest to your question:',
        'बिना इंटरनेट के मैं केवल आपके फ़ोन की गाइड से पढ़ सकता हूँ। आपके सवाल के सबसे पास:',
        'Bina internet ke main sirf aapke phone ki guide se padh sakta hoon. Aapke sawal ke sabse paas:',
      ),
      if (place != null) '**${place.name}**',
      ...hits,
    ].join('\n\n'),
  );
}
