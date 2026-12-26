// lib/features/ai/assistant/alone.dart
//
// What the phone answers by itself, with no internet: somebody in danger, help nearby, the trip, how safe it is here, and what the guide
// on the phone says. At once, from what is on the phone and never made up. Our own Reader says what is asked, in every language of the
// app; while it is not on the phone, a few words do.
import 'package:flutter_edge_ai/flutter_edge_ai.dart' show FunctionCallResponse;
import 'package:intl/intl.dart' show DateFormat;

import '../../guide/city_pack.dart' show CityPack, PackService, PackPlace, distanceKm;
import '../../near/near.dart';
import '../../reminders/remind_on_phone.dart' show madeHere, remindHint;
import '../../trips/trip_next_up.dart' show isOver;
import '../../trips/trip_plan.dart';
import '../rag/guide_matcher.dart' show GuideMatcher;
import '../rag/guide_vectors.dart' show GuideFound, GuideNote, everywhere;
import '../reader/phone_reader.dart';
import 'alone_day.dart';
import 'assistant_tool_data.dart';
import 'assistant_tools.dart';
import 'chat_memory.dart' show Recalled, recallsSurely;
import 'chat_v2.dart' show ChatAction, urgentButtons;
import 'danger.dart';
import 'follow_up.dart' show inFull, looksBack, questionIn;
import 'guide_answer.dart';
import 'guide_topics.dart';
import 'known.dart';
import 'phrases.dart';
import 'static_answers.dart';

/// [more]: the guide's own words, from which a model on the phone can write an answer; [sure]: they fit so well that they are one already;
/// [further]: the guide has more to say about it ([guideGoesOnWith]); [nothing]: that is no answer, the phone has none; with [more] a model could guess.
typedef Alone = ({String text, List<Map<String, Object?>> cards, List<ChatAction> actions, bool more, bool sure, bool further, bool nothing});

final _around = RegExp(
  r'\b(?:near(?:est|by)?|closest|close by|around (?:here|me)|where (?:can|do) (?:i|we)|where is (?:a|an|the|any)|find (?:me )?an?|paas|nazdeek|kahan|kaha|'
  r'chahiye)\b|पास|नज़दीक|नजदीक|कहाँ|कहां',
  caseSensitive: false,
);

/// "ATM in Jaipur", "Shimla mein hospital": short, and nothing else is asked.
final _inSomeTown = RegExp(
  r'^\W*(?:\w+\W+){0,3}(?:atms?|hospitals?|clinics?|doctors?|pharmacy|pharmacies|medicals?|police|toilets?|petrol|hotels?|hostels?|lodges?)\W+'
  r'(?:(?:shops?|stores?|stations?|pumps?|rooms?)\W+)?(?:in|at)\W+\w+(?:\W+\w+){0,2}\W*$|'
  r'^\W*\w+(?:\W+\w+)?\W+(?:mein|me|main)\W+(?:\w+\W+)?(?:atm|hospital|clinic|doctor|medical|police|toilet|petrol|hotel|hostel|lodge)\w*(?:\W+\w+){0,2}\W*$',
  caseSensitive: false,
);
final tripWords = RegExp(
  r"\bwhere (?:are we (?:going|heading|off to)|do we go|to)(?: now| next)?\W*$|^\W*(?:(?:ab|aage|abhi|next|hum\w*) )*(?:kahan?|kidhar) jaa?na hai\W*$|"
  r"^\W*(?:aage|next|[iu]ske baad) (?:kahan?|kya)\b.{0,12}\bhai\W*$|^\W*(?:(?:अब|आगे|हमें|इसके बाद) )*(?:कहाँ|कहां) जाना है\W*$|^\W*(?:आगे|इसके बाद) क्या.{0,8}है\W*$|"
  r"\b(?:my|our|next) (?:next )?(?:trip|train|bus|flight|ticket|plan|hotel|booking|seat|berth|coach|pnr|journey|ride|stay)\b|\bwhat'?s next\b|"
  r"\bwhich (?:seats?|berths?|coach|train|bus|flight|hotel|room) (?:do|did|are|is|am|have) (?:i|we|my|our|mine|ours)\b|"
  r"\bwhat is next\b|\bplan for (?:today|tomorrow)\b|\b(?:when|what time) (?:do|does|is|are|should|must|will) (?:i|we|my|our)\b.*\b(?:leave|reach|arrive|go|"
  r"train|bus|flight|check)\b|"
  r"\b(?:mer[aie]|hamar[aie]|apn[aie]|agl[aie]|maz[aie]|majh[aie]|pudh\w+)\s+(?:agl[aie]\s+)?(?:safar|yatra|pravas|trip|train|gaa?di|bus|flight|ticket|hotel|seat|"
  r"booking|plan)\b|\b(?:kab|kitne baje|kiti vajta|kadhi)\b.*\b(?:nikal\w*|nigh\w*|jaa?na|pahunch\w*)\b|"
  r"(?:मेरा|मेरी|मेरे|हमारा|हमारी|हमारे|अगला|अगली|माझा|माझी|माझे|पुढची|पुढचा)\s+(?:अगला\s+|अगली\s+)?(?:सफ़र|सफर|यात्रा|प्रवास|ट्रिप|ट्रेन|गाड़ी|गाडी|बस|फ़्लाइट|फ्लाइट|"
  r"टिकट|तिकीट|होटल|सीट|बुकिंग)|(?:कब|कितने बजे|कधी)\s.*(?:निकल|जाना|पहुँच|पहुंच|निघ)",
  caseSensitive: false,
);

/// What of the trip they ask about.
final _rides = <(RegExp, TravelMode)>[
  (RegExp(r'\b(?:train|rail\w*)\b|ट्रेन|रेल', caseSensitive: false), TravelMode.train),
  (RegExp(r'\bbus(?:es)?\b|(?:^|\s)बस(?:\s|$)', caseSensitive: false), TravelMode.bus),
  (RegExp(r'\b(?:flight|plane)\b|फ़्लाइट|फ्लाइट', caseSensitive: false), TravelMode.flight),
];

/// "When is the toy train", "train kab hai": theirs, also without "my". The first, the last and every train are the guide's matter.
final _when = RegExp(r"\b(?:when(?:'?s)?|what time|which time|ka time|time kya|kab|kitne baje|kiti vajta|kadhi)\b|कब|कितने बजे|का समय|कधी|किती वाजता", caseSensitive: false);
final _anyRide = RegExp(
  r'\b(?:first|last|every|each|often|frequen\w*|usually|daily|timings?|time ?table|schedule|pehl[ai]|aa?khri|shevtch[ai]|har|best|book|buy|was|were|built|opened|started|history|tha|thi|bani)\b|पहली|आख़िरी|आखिरी|आखरी|शेवटची|पहिली|रोज़|रोज ',
  caseSensitive: false,
);
final _toyTrain = RegExp(r'\btoy ?train\b|\b(?:mountain|hill|heritage|nilgiri|himalayan) (?:railway|train)\b|टॉय ट्रेन|टॉयट्रेन', caseSensitive: false);

/// The towns of India's mountain railways: a train between two of them is the toy train.
final _hillStops = RegExp(
  r'mettupal|coonoor|wellington|aruvankadu|ketti|lovedale|\booty\b|udh?aga|darjeeling|ghu?m\b|kurseong|new jalpaiguri|kalka|barog|solan|shimla|neral|matheran|pathankot|kangra|joginder',
  caseSensitive: false,
);
final _from = RegExp(r'\bfrom \w|\w (?:se|hun|hoon)\b| से |हून ', caseSensitive: false);
final _fromOrTo = RegExp(
  r'\b(?:to|from|for|between|via) \w|\w (?:se|ke liye|jane wali|jaane wali|la|hun|hoon)\b| से | के लिए|जाने वाली|'
  r'(?<!\b(?:aaj|kal|udya|parso|subah|sham|shaam|dopahar|raat|trip|safar|train|bus|flight)) (?:ki|ka|ke|wali|waali|chi|cha) (?:toy ?)?(?:train|bus|flight|gaa?di)\b',
  caseSensitive: false,
);
final _bed = RegExp(r'\b(?:hotel|room|stay|check ?in|check ?out|hostel|homestay)\b|होटल|कमरा', caseSensitive: false);
final _going = RegExp(r'\b(?:journey|safar|yatra|pravas|travel|ride)\b|सफ़र|सफर|यात्रा|प्रवास', caseSensitive: false);
final _tomorrow = RegExp(r'\b(?:tomorrow|kal|udya)\b|कल|उद्या', caseSensitive: false);
final _safe = RegExp(
  r'\b(?:is it|is this|am i|are we|how) safe\b|\bsafety score\b|\bsafe (?:here|now)\b|\bsurakshit\b|सुरक्षित',
  caseSensitive: false,
);

/// A whole plan is asked: only the server can check times and ways for one.
final _plans = RegExp(
  r"\b(?:plan|itinerary)\b.{0,20}\b(?:my|our|a|the|for|day|morning|afternoon|evening|today|tomorrow)\b|\bthings to do\b|\bplaces to (?:see|visit)\b|"
  r'\bwhat (?:can|should|shall|do) (?:i|we) (?:see|visit)\b|\bwhat to (?:see|visit)\b|\b(?:kya|kahan|kaha) (?:dekh|ghoom|ghum)\w*|(?:क्या|कहाँ|कहां) (?:देख|घूम)',
  caseSensitive: false,
);

/// "What to do" is a wish for ideas by itself, or for a place or a time. Behind something that has happened ("my bag is gone, what to do")
/// it asks for advice.
final _ideas = RegExp(
  r'^\W*(?:(?:ok|okay|so|and|now|hi|hey|saarthi|bhai|tell me|suggest|here|today|tonight|tomorrow|aaj|kal|ab|yahan?|abhi|(?:in|at|near|around) \w+|\w+ (?:me|mein))\W+)*'
  r'(?:what (?:(?:can|should|shall|do) (?:i|we)|to) do|kya kar\w*)\b|'
  r'\bwhat (?:(?:can|should|shall|do) (?:i|we)|to) do (?:(?:in|at|near|around) (?!case|an?\b)|here|today|tonight|tomorrow|this (?:morning|afternoon|evening|weekend))|'
  r'^\W*(?:(?:आज|कल|अब|यहाँ|यहां|शाम को|[\p{L}\p{M}]+ में)\s+)*क्या कर',
  caseSensitive: false,
  unicode: true,
);

/// Nothing but a greeting or thanks: no model has to think about it.
final _hello = RegExp(r'^\W*(?:hi+|hello|hey+|namaste|namaskar|good (?:morning|afternoon|evening)|नमस्ते|नमस्कार)(?:\W+(?:saarthi|there|bhai|ji|जी))?\W*$', caseSensitive: false);
final _thanks = RegExp(r'^\W*(?:ok(?:ay)?\W+)?(?:thanks?(?: you)?|thank you|thx|shukriya|dhanyavaa?d|धन्यवाद|शुक्रिया)(?:\W+(?:saarthi|so much|a lot|very much|bhai|ji))?\W*$', caseSensitive: false);

/// Numbers that help are read out, never written by a model.
final _numbers = RegExp(
  r'\b(?:helplines?|(?:emergency|police|ambulance|fire|women|tourist)\W+(?:\w+\W+)?(?:numbers?|helpline)|numbers? (?:of|for) (?:the )?(?:police|ambulance|fire))\b|हेल्पलाइन',
  caseSensitive: false,
);

/// What of a place they ask about, by the field of its card.
final _fields = <(RegExp, String)>[
  (RegExp(r'\b(?:tickets?|prices?|costs?|fees?|entry|charges?|kitn[ae] (?:ka|ki|paise|rupaye))\b|टिकट|फ़ीस', caseSensitive: false), 'tickets'),
  (RegExp(r'\b(?:open|opens|close[sd]?|timings?|hours|khula|khulta|band)\b|खुल|बंद', caseSensitive: false), 'hours'),
  (RegExp(r'\b(?:how (?:do|can|to|should).{0,12}(?:reach|get|go)|kaise (?:ja|pahunch)\w*)\b|कैसे (?:जा|पहुँच|पहुंच)', caseSensitive: false), 'how_to_reach'),
  (RegExp(r'\b(?:how (?:long|much time)|kitna (?:time|samay))\b|कितना समय', caseSensitive: false), 'time_needed'),
  (RegExp(r'\b(?:best time|when (?:should|to))\b|कब जाना', caseSensitive: false), 'best_time'),
];
const _fieldNames = {
  'tickets': ('Tickets', 'टिकट', 'Ticket'),
  'hours': ('Open', 'खुलने का समय', 'Khulne ka samay'),
  'how_to_reach': ('How to get there', 'कैसे पहुँचें', 'Kaise pahunchein'),
  'time_needed': ('Time to keep', 'कितना समय', 'Kitna samay'),
  'best_time': ('Best time', 'सबसे अच्छा समय', 'Sabse achha samay'),
};
final _thisPlace = RegExp(
  r'\b(?:about|special|history|story|famous|built|old|open|close[sd]?|tickets?)\b.*\b(?:this|here)\b|\b(?:this|yeh|ye|is) (?:place|temple|fort|museum|palace|monument|church|mosque|'
  r'mandir|jagah|[kq]il[ae]|mahal|masjid|bagh|udyan|jheel|talab)\b|(?:यह|इस|हे|हा|ह्या|या) (?:जगह|जागा|मंदिर|किल|महल|मस्जिद|बाग|झील)',
  caseSensitive: false,
);

/// More than "what is this".
final _wants = RegExp(
  r'\b(?:who|whose|whom|when|why|how|which|built|old|age|history|story|legend|king|dynasty|style|heritage|rules?|allowed|kisne|kisn[ei]|kisk[aie]|kab|ky[uo]n?|kitn[aei]|itihas|kahani|raja|koni|kadhi|kon)\b|'
  r'किसने|किसका|कब|क्यों|कितन|इतिहास|कहानी|कोणी|कधी|किती',
  caseSensitive: false,
);
final _pointing = RegExp(
  r'\b(?:this|yeh|ye|is|hya|ha|he) (?:place|temple|fort|museum|palace|monument|church|mosque|mandir|jagah|[kq]il[ae]|mahal|masjid|bagh|udyan|jheel|talab)\b|'
  r'(?:यह|इस|हे|हा|ह्या|या) (?:जगह|जागा|मंदिर|किल[ाे]|महल|मस्जिद|बाग|झील)|\b(?:this|here|it)\b',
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
  'होटल': NearKind.hotel,
  'हॉटेल': NearKind.hotel,
  'रेस्टोरेंट': NearKind.food,
  'खाना': NearKind.food,
  'जेवण': NearKind.food,
  'स्टेशन': NearKind.station,
};

/// "Hotel near the railway station", "station ke paas hotel": what they look for stands on the other side of what it is near.
final _beside = RegExp(r'\b(?:near|close to|next to|beside)\b', caseSensitive: false);
final _besideHindi = RegExp(r'(?:\bke (?:paas|pass|nazdeek)\b|\b(?:javal|jawal)\b|के (?:पास|नज़दीक|नजदीक)|जवळ)', caseSensitive: false);

/// The kinds a few words name, when the Reader is not here.
NearKind? kindSaid(String said) {
  if (_beside.firstMatch(said) case final m?) {
    if (_kindIn(said.substring(0, m.start)) case final kind?) return kind;
  }
  if (_besideHindi.firstMatch(said) case final m?) {
    if (_kindIn(said.substring(m.end)) case final kind?) return kind;
  }
  return _kindIn(said);
}

NearKind? _kindIn(String said) {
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
        .where((w) => words.contains(w) || words.contains('${w}s') || w.endsWith('s') && words.contains(w.substring(0, w.length - 1)))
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
    inDanger(said) || ((await PhoneReader.instance.read(said, before: before))?.inDanger ?? false);

/// Null when this is nothing the phone knows. [hasModel]: an offline model can write the rest, and does it better than a list; only what
/// must not wait or must not be guessed is said here then. [small]: that model is a small one. It makes places, prices and plans up, and
/// needs half a minute for it, so all the phone knows by itself comes first. [quick]: a good model that writes fast enough here to be waited
/// for, so what the guides say goes to it (guide_answer.dart) instead of being shown as it stands there. [before]: their last question and the answer to it.
/// [chat]: all that was said, for questions that lean on it or ask for it.
Future<Alone?> answerAlone(
  String said, {
  String language = 'en',
  bool hasModel = false,
  bool small = false,
  bool quick = false,
  (String, String)? before,
  ChatSoFar chat = const ChatSoFar(),
  AssistantTools tools = const AssistantTools(),
  PhoneReader? reader,
}) async {
  final whole = said;
  said = questionIn(whole);
  final long = said.length < whole.length, r = await (reader ?? PhoneReader.instance).read(said, before: before);
  if (inDanger(whole) || (r?.inDanger ?? false)) return _urgent(whole, language, tools);
  final packs = await tools.host.packs();
  if (phraseSaid(said, packs: packs, at: await tools.host.position()) case final phrase?) return _only(phrase);
  // "Which hotel did you suggest": it stands in the chat, word for word.
  if (looksBack(said)) {
    if (await chat.find(inFull(said, chat.asked, packs).full) case [final first, ...]) return _fromChat(first, said, language, more: hasModel, small: small);
  }
  // "And a hospital?" is read with the question before it.
  final typed = said, meant = inFull(said, chat.asked, packs);
  // Where the Reader is not sure, or not here, the words decide.
  final what = r?.what;
  if (what == 'near' || what == null && (_around.hasMatch(meant.full) || _inSomeTown.hasMatch(meant.full))) {
    // It knows the kind in every language, but was taught before these two were added.
    said = meant.full;
    final told = kindSaid(typed) ?? kindSaid(said), kind = told == NearKind.view || told == NearKind.market ? told : NearKind.of(r?.kind) ?? told;
    // Around a town they are not in, its guide knows; what is near them says nothing about it.
    if (kind != null) {
      if (!await _elsewhere(said, tools)) return _near(kind, language, hasModel && !small, tools);
      if (await _inTown(kind, said, language, tools) case final there?) return there;
    }
    said = typed;
  }
  if (what == null || const {'trip', 'fact', 'way', 'plan', 'idea'}.contains(what)) {
    if (await tools.host.trip() case final view?) {
      final rides = rideAsked(said, view.plan, tools.host.now());
      if (rides.isNotEmpty) return _tripNow(said, language, tools, rides);
      final now = tools.host.now();
      if (dayAsked(said, now) case final day? when view.plan.items.isNotEmpty) {
        final told = dayTold(view.plan, day, now, language);
        if (!told.free || !wantsIdea.hasMatch(said)) {
          await tools.runShown(const FunctionCallResponse(name: 'get_my_trip', args: {}));
          return _only('${told.text}\n\n${_fromPlan(language)}');
        }
      }
    }
  }
  // Their own trip and how safe it is here are told as they are kept, also when a model could write them: a small one makes up a seat.
  if (what == 'trip' || what == null && tripWords.hasMatch(said)) {
    if (await _tripNow(said, language, tools) case final told?) return told;
    if (chat.exchanges.isEmpty) return null;
  }
  if (what == 'safety' || what == null && _safe.hasMatch(said)) return _safeHere(language, tools);
  if (hasModel && _numbers.hasMatch(said)) return _only(StaticAnswers.emergencyNumbers);
  if (hasModel && quick && !small) return null;
  if (_hello.hasMatch(said)) {
    return _only(
      _by(
        language,
        'Namaste! Without internet I still know your trip, help near you, how safe it is here, useful sentences and what your city guides say.',
        'नमस्ते! बिना इंटरनेट के भी मुझे आपकी यात्रा, पास की मदद, यहाँ की सुरक्षा, काम के वाक्य और आपकी सिटी गाइड पता है।',
        'Namaste! Bina internet ke bhi mujhe aapki trip, paas ki madad, yahan ki suraksha, kaam ke vaakya aur aapki city guide pata hai.',
      ),
    );
  }
  if (_thanks.hasMatch(said)) return _only(_by(language, 'Happy to help. Have a good trip!', 'ख़ुशी हुई। यात्रा शुभ हो!', 'Khushi hui. Yatra shubh ho!'));
  // The numbers to call and how to set a reminder are said by the router.
  if (remindHint(said) case final hint?) return hasModel ? _only(hint) : null;
  if (!hasModel && StaticAnswers.match(said) != null) return null;
  if (_plans.hasMatch(said) || _ideas.hasMatch(said) || what == 'plan') {
    if (await _whatIsHere(language, tools) case final here?) return here;
  }
  if (hasModel && quick && !small) return null;
  if (what != null && !const {'fact', 'idea', 'plan', 'near', 'way', 'trip'}.contains(what)) return null;
  // What to do with a long text, only a model can.
  if (long && hasModel) return null;
  final known = await whatIsKnown(said, tools.host, chat: chat);
  if (known.fromChat) {
    // About the answer right above, a model can say more than that answer again.
    if (hasModel && known.meant.leans && known.said.first.exchange.id == chat.exchanges.lastOrNull?.id) return null;
    return _fromChat(known.said.first, said, language, more: hasModel, small: small);
  }
  // It leans on what was said before, and the guide does not know it either: that is for the model, which gets to read it.
  if (hasModel && known.meant.leans && !known.meant.whole && !(known.guide?.sure ?? false)) return null;
  if (looksBack(said) && !(known.guide?.sure ?? false)) return _only(_notInChat(language), nothing: true);
  return _guide(known.meant.full, language, tools, hasModel: hasModel, small: small);
}

String _notInChat(String language) => _by(
  language,
  'I find nothing about this in the chats kept on this phone.',
  'इस फ़ोन पर रखी बातचीत में इसके बारे में कुछ नहीं मिला।',
  'Is phone par rakhi chats mein iske baare mein kuch nahi mila.',
);

/// Of what was answered before, what has to do with [said], in the same words. Where it stands is not said: they asked for the hotel, not for
/// the place in the chat. The card is not drawn; it keeps track of what the talk went back to.
Alone _fromChat(Recalled found, String said, String language, {required bool more, required bool small}) {
  final e = found.exchange, lines = e.about(said);
  // Of ten questions about what was never said six came over the lower bound, none over this one.
  final sure = found.score >= recallsSurely;
  final text = [
    if (!sure) _by(language, 'I think you mean this:', 'शायद आप यह पूछ रहे हैं:', 'Shayad aap yeh pooch rahe hain:'),
    if (lines.length == 1) _ended(lines.first) else [for (final l in lines) '- ${_ended(l)}'].join('\n'),
  ].join('\n\n');
  return (
    text: text,
    cards: [
      {'type': 'earlier', 'v': 1, 'id': 'earlier-${e.id}', 'message': e.id, 'fallback': '', madeHere: true},
    ],
    actions: const [],
    more: more,
    // Out of the same lines a small model had 9 to 27 of 42 right, these lines themselves 37: it writes below them only when asked to.
    sure: sure || small,
    further: false,
    nothing: false,
  );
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
  final hurt = isHurt(said), kinds = hurt ? const [NearKind.hospital, NearKind.police] : const [NearKind.police, NearKind.hospital];
  final at = await tools.host.position();
  final untilThen = await _firstAid(said, tools), spot = await _spot(tools);
  return (
    text: [
      _by(
      language,
      '**${_call112[language] ?? 'Call 112 now.'}** It reaches the police, an ambulance and the fire brigade from any phone.\n\n'
          '${hurt ? 'Stay with whoever is hurt.' : 'Go where other people are, if you can.'} **SOS** alerts your groups and, without internet, nearby phones running Saarthi.',
      '**अभी 112 पर कॉल करें।** इससे पुलिस, एम्बुलेंस और फायर ब्रिगेड, किसी भी फ़ोन से मिलती है।\n\n'
          '${hurt ? 'जिसे चोट लगी है उसके साथ रहें।' : 'हो सके तो वहाँ जाएँ जहाँ और लोग हों।'} **SOS** आपके ग्रुप को और, बिना इंटरनेट के, पास के Saarthi वाले फ़ोनों को ख़बर देता है।',
      '**Abhi 112 par call kijiye.** Isse police, ambulance aur fire brigade, kisi bhi phone se milti hai.\n\n'
          '${hurt ? 'Jise chot lagi hai uske saath rahiye.' : 'Ho sake to wahan jaiye jahan aur log hon.'} **SOS** aapke groups ko aur, bina internet ke, paas ke Saarthi wale phones ko khabar deta hai.',
      ),
      if (spot != null) '**${_by(language, 'Say where you are', 'बताएँ कि आप कहाँ हैं', 'Bataiye aap kahan hain')}:** $spot',
      if (untilThen.isNotEmpty) ...[
        '**${_by(language, 'Until help is there', 'मदद आने तक', 'Madad aane tak')}**',
        [for (final n in untilThen) '- ${_ended(n.text)}'].join('\n'),
      ],
    ].join('\n\n'),
    cards: [
      if (at != null)
        for (final k in kinds)
          if (await _found(k, at) case final f? when f.places.isNotEmpty) nearCard(k, f.places.take(2).toList()),
    ],
    actions: urgentButtons,
    more: false,
    sure: true,
    further: false,
    nothing: false,
  );
}

/// "Near Clock Tower, Shimla (31.10440, 77.17090)": what somebody on the phone asks first.
Future<String?> _spot(AssistantTools tools) async {
  final at = await tools.host.exact();
  if (at == null) return null;
  // The one everybody knows, not the nearest dot; and its own town: the last one looked up may lie hours behind them.
  final near = guidePlacesNear(await tools.host.packs(), at, withinKm: 15, n: 60);
  final beside = near.where((g) => g.km! <= 0.5).toList()..sort((a, b) => tells(b.place).compareTo(tells(a.place)));
  final sight = beside.firstOrNull ?? near.firstOrNull;
  final town = sight?.pack.name ?? await tools.host.currentCity();
  final name = switch (sight) {
    null => null,
    final s when s.km! <= 0.5 => s.place.name,
    final s => '${s.km! < 10 ? s.km!.toStringAsFixed(1) : s.km!.round()} km from ${s.place.name}',
  };
  return '${[?name, ?town].join(', ')} (${at.lat.toStringAsFixed(5)}, ${at.lng.toStringAsFixed(5)})'.trim();
}

/// What to do for a snake bite or a faint until the ambulance comes, when the phone knows exactly this. The number to call never waits for it.
Future<List<GuideNote>> _firstAid(String said, AssistantTools tools) async {
  final found = await askGuides(said, tools.host).timeout(const Duration(milliseconds: 1500), onTimeout: () => null);
  if (found == null || !found.sure || found.notes.first.cityId != everywhere) return const [];
  return [for (final n in found.said) if (n.part == 'health' || n.part == 'safety') n];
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

/// Whether they name a town that is not the one they are in.
Future<bool> _elsewhere(String said, AssistantTools tools) async {
  final packs = await tools.host.packs(), named = townsSaid(packs, said);
  if (named.isEmpty) return namesElsewhere(said, packs);
  final at = await tools.host.position();
  if (at == null) return false;
  // A town's guide may reach far into the country around it: they are in the one whose middle is nearest.
  double off(CityPack p) => p.lat == null || p.lng == null ? 9 : distanceKm(at.lat, at.lng, p.lat!, p.lng!);
  final here = packs.where((p) => p.covers(at.lat, at.lng, marginKm: 5)).toList()..sort((a, b) => off(a).compareTo(off(b)));
  return !named.any((p) => identical(p, here.firstOrNull) || p.covers(at.lat, at.lng, marginKm: 5) && off(p) < 8);
}

final _train = RegExp(r'\b(?:railway|train|rly)\b|\bjunction\b|रेलवे', caseSensitive: false);
final _bus = RegExp(r'\bbus\b|बस ', caseSensitive: false);
final _otherStop = RegExp(r'\b(?:bus|airport|metro|depot|terminal)\b', caseSensitive: false);

/// Help, money and beds in a town they are not in yet. Its guide holds where they are, so an ATM at the station is known before they get
/// there. Null: the guide's own words may know more.
Future<Alone?> _inTown(NearKind kind, String said, String language, AssistantTools tools) async {
  final pack = townsSaid(await tools.host.packs(), said).firstOrNull;
  if (pack == null) return null;
  if (kind == NearKind.hotel || kind == NearKind.hostel) {
    if ((await askGuides(said, tools.host))?.sure ?? false) return null;
    final view = await tools.host.trip(), now = tools.host.now();
    final booked = [
      if (view != null)
        for (final i in tripAsked('hotel', view.plan, now))
          if (i.kind == ItemKind.stay)
            if (i.place case TripSpot(:final lat?, :final lng?) when pack.covers(lat, lng, marginKm: 5)) i,
    ].firstOrNull;
    return _only(
      [
        if (booked != null)
          _by(
            language,
            'Your trip has a place to sleep in ${pack.name}: **${booked.label}**, ${whenText(booked.start)}.',
            '${pack.name} में आपके ठहरने की जगह तय है: **${booked.label}**, ${whenText(booked.start)}।',
            '${pack.name} mein aapka stay tay hai: **${booked.label}**, ${whenText(booked.start)}.',
          ),
        _by(
          language,
          'The guides on your phone list no places to stay. With internet I can find some in ${pack.name}.',
          'आपके फ़ोन की गाइड में ठहरने की जगहें नहीं हैं। इंटरनेट मिलने पर मैं ${pack.name} में ढूँढ सकता हूँ।',
          'Aapke phone ki guides mein rukne ki jagah nahi hai. Internet milne par main ${pack.name} mein dhoondh sakta hoon.',
        ),
      ].join('\n\n'),
    );
  }
  if (kind.guide == null) return null;
  final from = _stopSaid(pack, said);
  final at = from?.$2 ?? switch ((pack.lat, pack.lng)) { (final a?, final o?) => (lat: a, lng: o), _ => null };
  final found = at == null ? null : await _found(kind, at);
  if (found == null || found.places.isEmpty) return null;
  final first = found.places.first, far = first.metres == null ? null : metresText(first.metres!);
  final near = from?.$1 ?? _by(language, 'the middle of ${pack.name}', '${pack.name} के बीच', '${pack.name} ke beech');
  return _only(
    [
      _by(
        language,
        '**${first.name}** is the nearest to $near${far == null ? '' : ', $far from there'}.',
        '$near से सबसे पास **${first.name}** है${far == null ? '' : ', वहाँ से $far'}।',
        '$near se sabse paas **${first.name}** hai${far == null ? '' : ', wahan se $far'}.',
      ),
      _by(
        language,
        'This is from the guide on your phone, so opening hours may have changed.',
        'यह आपके फ़ोन की गाइड से है, खुलने का समय बदला हो सकता है।',
        'Yeh aapke phone ki guide se hai, khulne ka samay badla ho sakta hai.',
      ),
    ].join(' '),
    // The distances are from there, not from them: the card says so.
    cards: [
      {...nearCard(kind, found.places), 'title': '${kind.label}, ${pack.name}'},
    ],
  );
}

/// The place of the town they mean: a sight by its name, its railway station or its bus stand.
(String, LatLng)? _stopSaid(CityPack pack, String said) {
  if (placeSaid([pack], said)?.place case final p? when p.lat != null && p.lng != null) return (p.name, (lat: p.lat!, lng: p.lng!));
  final bus = _bus.hasMatch(said);
  if (!bus && !_train.hasMatch(said)) return null;
  final stops = [
    for (final s in pack.services)
      if (s.category == 'transport' && (bus ? _bus.hasMatch(s.name) : !_otherStop.hasMatch(s.name)))
        // Of all the small stations the one called after the town.
        if (bus || RegExp(r'\bjunction\b', caseSensitive: false).hasMatch(s.name) || townsSaid([pack], s.name).isNotEmpty) s,
  ];
  if (stops.isEmpty) return null;
  double off(PackService s) => (townsSaid([pack], s.name).isEmpty ? 30 : 0) + (pack.lat == null || pack.lng == null ? 0 : distanceKm(pack.lat!, pack.lng!, s.lat, s.lng));
  final s = stops.reduce((a, b) => off(b) < off(a) ? b : a);
  return (s.name, (lat: s.lat, lng: s.lng));
}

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
    more: false,
    sure: true,
    further: false,
    nothing: false,
  );
}

Alone _only(String text, {bool more = false, bool sure = true, bool further = false, bool nothing = false, List<Map<String, Object?>> cards = const []}) =>
    (text: text, cards: cards, actions: const [], more: more, sure: sure, further: further, nothing: nothing);

/// The steps of the trip [said] asks about: a kind of ride, the hotel, a town of the plan, tomorrow. A wish nothing fits is let go,
/// the last one first. Steps behind them are never told.
List<TripItem> tripAsked(String said, TripPlan plan, DateTime now) {
  final ahead = [
    for (final i in tripAhead(plan, now))
      if (i.mark == null && i.status != 'cancelled' && !i.isTown && i.start != null)
        if (hasClock(i.start) ? tripTime(i.start)!.isAfter(now) : i.kind == ItemKind.stay && !isOver(i, now)) i,
  ];
  final modes = {for (final (words, mode) in _rides) if (words.hasMatch(said)) mode};
  bool named(TripSpot? s) => [s?.city, s?.name].nonNulls.any((n) => GuideMatcher.says(said, n));
  final tomorrow = DateTime(now.year, now.month, now.day + 1);
  final wishes = <bool Function(TripItem)>[
    if (_tomorrow.hasMatch(said)) (i) => tripDay(i.start) == tomorrow,
    if (modes.isNotEmpty) (i) => i.kind == ItemKind.travel && modes.contains(i.mode) else if (_bed.hasMatch(said)) (i) => i.kind == ItemKind.stay else if (_going.hasMatch(said)) (i) => i.kind == ItemKind.travel,
    if (ahead.any((i) => named(i.spot))) (i) => named(i.spot),
  ];
  for (var n = wishes.length; n > 0; n--) {
    final fit = ahead.where((i) => wishes.take(n).every((w) => w(i))).toList();
    if (fit.isNotEmpty) return fit;
  }
  return ahead;
}

/// The rides ahead that "when is the train" means; none where it is no such question, or one about a ride they have not planned.
List<TripItem> rideAsked(String said, TripPlan plan, DateTime now) {
  final toy = _toyTrain.hasMatch(said), modes = {for (final (words, mode) in _rides) if (words.hasMatch(said)) mode};
  if (modes.isEmpty && !toy || !_when.hasMatch(said) || _anyRide.hasMatch(said)) return const [];
  bool hill(TripSpot? s) => [s?.city, s?.name].nonNulls.any(_hillStops.hasMatch);
  final rides = [
    for (final i in tripAhead(plan, now))
      if (i.kind == ItemKind.travel && i.mark == null && i.status != 'cancelled' && hasClock(i.start) && tripTime(i.start)!.isAfter(now))
        if (toy ? i.mode == TravelMode.train && hill(i.from) && hill(i.to) : modes.contains(i.mode)) i,
  ];
  bool named(TripSpot? s) => [s?.city, s?.name].nonNulls.any((n) => GuideMatcher.says(said, n));
  // "The Shimla bus" goes there, unless they say from.
  final way = _from.hasMatch(said) ? (TripItem i) => i.from : (TripItem i) => i.to;
  final right = [for (final i in rides) if (named(way(i))) i];
  final there = right.isNotEmpty ? right : [for (final i in rides) if (named(i.from) || named(i.to)) i];
  if (there.isEmpty && _fromOrTo.hasMatch(said)) return const [];
  final some = there.isEmpty ? rides : there, tomorrow = DateTime(now.year, now.month, now.day + 1);
  final then = [for (final i in some) if (tripDay(i.start) == tomorrow) i];
  return _tomorrow.hasMatch(said) && then.isNotEmpty ? then : some;
}

/// A place to sleep reads like a place to see without its word.
String _called(TripItem i, String language) =>
    i.kind == ItemKind.stay ? _by(language, 'Stay: ${i.label}', 'ठहरना: ${i.label}', 'Rukna: ${i.label}') : i.label;

String _fromPlan(String language) => _by(
  language,
  '_From the plan kept on your phone. Delays are not known without internet._',
  '_आपके फ़ोन में रखी योजना से। देरी का पता बिना इंटरनेट के नहीं चलता।_',
  '_Aapke phone mein rakhe plan se. Deri ka pata bina internet ke nahi chalta._',
);

/// Written from their plan: it may only leave the phone when they share that.
bool isOfPlan(String answer) => ['en', 'hi', 'hi-Latn'].any((l) => answer.contains(_fromPlan(l).split('.').first.split('।').first));

Future<Alone?> _tripNow(String said, String language, AssistantTools tools, [List<TripItem>? those]) async {
  final view = await tools.host.trip(), now = tools.host.now();
  if (view == null || view.plan.items.isEmpty) return null;
  // The step with "Open trip" under it, as the offline model shows it.
  await tools.runShown(const FunctionCallResponse(name: 'get_my_trip', args: {}));
  final hits = those ?? tripAsked(said, view.plan, now), next = hits.firstOrNull;
  if (next == null) return null;
  final later = hits.skip(1).take(4);
  return _only(
    [
      '**${_called(next, language)}**, ${whenText(next.start)}',
      if (next.kind == ItemKind.travel)
        if (next.from?.name case final a?)
          if (next.to?.name case final b?) '\n${_by(language, 'From $a to $b', '$a से $b', '$a se $b')}',
      if (next.seat case final s? when s.isNotEmpty) '\n${_by(language, 'Seat $s', 'सीट $s', 'Seat $s')}',
      if (later.isNotEmpty) ...[
        '',
        _by(language, 'After that:', 'उसके बाद:', 'Uske baad:'),
        '',
        for (final i in later) '- ${whenText(i.start)}: ${_called(i, language)}',
      ],
      '',
      _fromPlan(language),
    ].join('\n').trim(),
  );
}

/// "Moderate Risk" of the score, in their words.
String _risk(String risk, String language) {
  final r = risk.toLowerCase().replaceAll('risk', '').trim();
  return switch (r) {
    'low' => _by(language, 'low risk', 'कम जोखिम', 'kam khatra'),
    'moderate' || 'medium' => _by(language, 'moderate risk', 'थोड़ा जोखिम', 'thoda khatra'),
    'high' => _by(language, 'high risk', 'ज़्यादा जोखिम', 'zyada khatra'),
    _ => '$r risk',
  };
}

Future<Alone?> _safeHere(String language, AssistantTools tools) async {
  final s = await tools.host.score();
  if (s == null) return null;
  await tools.runShown(const FunctionCallResponse(name: 'safety_here', args: {}));
  final where = s.areaName, risk = _risk(s.risk, language);
  return _only(
    [
      _by(
        language,
        '**${s.score} of 100** ${where == null || where.isEmpty ? 'here' : 'in $where'}: $risk.',
        '${where == null || where.isEmpty ? 'यहाँ' : where}: **100 में से ${s.score}** ($risk)।',
        '${where == null || where.isEmpty ? 'Yahan' : where}: **100 mein se ${s.score}** ($risk).',
      ),
      for (final reason in s.reasons.take(3)) '- $reason',
    ].join('\n'),
  );
}

/// Their word for what a part of the guide is called.
const _sections = {
  'eat': 'food', 'eating': 'food', 'restaurant': 'food', 'khana': 'food', 'khane': 'food', 'dinner': 'food', 'lunch': 'food', 'breakfast': 'food', //
  'reach': 'getting there', 'travel': 'getting there', 'jana': 'getting there', 'stay': 'where to stay', 'hotel': 'where to stay',
  'sights': 'top sights', 'sightseeing': 'top sights', 'visit': 'top sights', 'buy': 'shopping', 'shop': 'shopping',
};
final _passage = RegExp(r'^In ([^,]+), ([^:]+?)(?: entry \d+)?: (.*)$', dotAll: true);

/// The sentences of the guide that hold at least half of the words that matter (more than half, unless their part is about it), under the name of their part: one shared word is no answer,
/// and neither is a whole page. The names of the [towns] stand everywhere and count for nothing.
List<String> _close(String said, List<String> passages, Set<String> towns) {
  final words = said.toLowerCase().split(RegExp('[^a-z]+')).where((w) => w.length > 2 && !_empty.contains(w) && !towns.contains(w)).toSet();
  if (words.isEmpty) return const [];
  bool has(String p, String w) => p.contains(w.length > 3 && w.endsWith('s') ? w.substring(0, w.length - 1) : w);
  (int, int, String)? best;
  for (final p in passages) {
    final m = _passage.firstMatch(p);
    // A place of the guide is told by its own card.
    if (m == null || m[3]!.startsWith('Name:')) continue;
    final part = m[2]!, low = part.toLowerCase();
    final sentences = m[3]!.replaceAll(RegExp(r'\s+'), ' ').split(RegExp(r'(?<=[.!?])\s+(?=[A-Z0-9])'));
    int hits(String text) => words.where((w) => has(text.toLowerCase(), w) || low.contains(_sections[w] ?? w)).length;
    final ranked = [for (final (n, s) in sentences.indexed) (hits(s), n)]..sort((a, b) => a.$1 != b.$1 ? b.$1.compareTo(a.$1) : a.$2.compareTo(b.$2));
    final (most, _) = ranked.first;
    // Of two that fit alike, the part that is about it.
    final about = words.where((w) => _sections[w] != null && low.contains(_sections[w]!)).length;
    if (most * 2 <= words.length && (about == 0 || most * 2 < words.length) || (best != null && most * 100 + about <= best.$1 * 100 + best.$2)) continue;
    final keep = {for (final (h, n) in ranked) if (h == most) n}.take(3).toSet();
    if (keep.length == 1 && keep.first + 1 < sentences.length) keep.add(keep.first + 1);
    best = (most, about, '**$part**\n\n${[for (final n in keep.toList()..sort()) sentences[n].trim()].join(' ')}');
  }
  return [?best?.$3];
}

/// Words that say nothing about what is asked.
final _empty =
    'what when where which who whom why how tell about there here should could would please know with this that does have some near want the and '
            'for are was were can you your our any all not from into out get got has had did will much many long take time best good there is'
        .split(' ')
        .toSet();

/// Instead of a plan nobody could check without internet: what is left of today, and the sights around them.
Future<Alone?> _whatIsHere(String language, AssistantTools tools) async {
  final now = tools.host.now(), at = await tools.host.position(), view = await tools.host.trip();
  final today = view == null
      ? const <TripItem>[]
      : [
          for (final i in tripAsked('', view.plan, now))
            if (tripDay(i.start) == DateTime(now.year, now.month, now.day)) i,
        ];
  // The town's guide and that of the city beside it may both know a sight.
  final names = <String>{};
  final all = at == null ? <GuidePlace>[] : guidePlacesNear(await tools.host.packs(), at, withinKm: 8, n: 40);
  all.sort((a, b) => tells(b.place).compareTo(tells(a.place)));
  final around = [
    for (final g in all)
      if (names.add(g.place.name.toLowerCase())) g,
  ].take(5).toList()..sort((a, b) => a.km!.compareTo(b.km!));
  if (today.isEmpty && around.isEmpty) return null;
  return (
    text: [
      _by(
        language,
        'A plan with checked times needs internet. This is what your phone knows:',
        'जाँचे हुए समय वाली योजना के लिए इंटरनेट चाहिए। आपका फ़ोन यह जानता है:',
        'Jaanche hue time wale plan ke liye internet chahiye. Aapka phone yeh jaanta hai:',
      ),
      if (today.isNotEmpty) ...[
        '',
        '**${_by(language, 'Still today', 'आज अभी बाकी', 'Aaj abhi baaki')}**',
        '',
        for (final i in today.take(4))
          i.kind == ItemKind.stay
              ? '- ${_called(i, language)}'
              : '- ${hasClock(i.start) ? '${DateFormat('h:mm a').format(tripTime(i.start)!).toLowerCase()}: ' : ''}${i.label}',
      ],
      if (around.isNotEmpty) ...['', '**${_by(language, 'Around you', 'आपके आसपास', 'Aapke aaspaas')}**'],
    ].join('\n'),
    cards: [
      if (around.isNotEmpty)
        nearCard(NearKind.sight, [
          for (final (pack: _, :place, :km) in around)
            NearPlace(name: place.name, lat: place.lat!, lng: place.lng!, metres: (km! * 1000).round(), hours: place.field('hours') ?? place.hours),
        ]),
    ],
    actions: const <ChatAction>[],
    more: false,
    sure: true,
    further: false,
    nothing: false,
  );
}

String _fromGuide(String language) => _by(language, '_From the guide on your phone._', '_आपके फ़ोन की गाइड से।_', '_Aapke phone ki guide se._');

/// What the guide on the phone says, in its own words. It is written in English.
Future<Alone?> _guide(String said, String language, AssistantTools tools, {required bool hasModel, required bool small}) async {
  // Asked 17 general questions, small models had 7 to 13 right and told the rest with the same certainty: they are not asked unless the
  // traveller wants that.
  Alone? nothing() => !hasModel
      ? _only(notInGuides(language), nothing: true)
      : small && !_chat.hasMatch(said)
      ? _only(notInGuides(language), nothing: true, more: true)
      : null;
  final packs = await tools.host.packs();
  var place = placeSaid(packs, said)?.place;
  if (place == null && _thisPlace.hasMatch(said)) {
    if (await tools.host.position() case final at?) place = _standingAt(packs, at, said);
  }
  final asked = place != null && _fields.any((f) => f.$1.hasMatch(said) && (place!.field(f.$2) ?? (f.$2 == 'hours' ? place.hours : null)) != null);
  // Who built "this temple" is looked for with the name of the temple.
  final here = place != null && _thisPlace.hasMatch(said), wants = !asked && here && _wants.hasMatch(said);
  // What the card of the sight says of it is all there is to say; everything else is looked for in the whole guide.
  if (place != null && !wants && (asked || here || _aboutIt.hasMatch(said))) {
    if (await _ofPlace(place, said, language, tools) case final told?) return told;
    place = null; // only a dot with a name
  }
  if (await askGuides(said, tools.host) case final found?) {
    // Not close enough to stand there as the answer, it is said that way; more of it, or a model's own answer, is a tap away under it.
    if (found.notes.isNotEmpty) return _said(found, packs, language, tools);
    if (place != null) return _ofPlace(place, said, language, tools);
    return nothing();
  }
  if (place != null) return _ofPlace(place, said, language, tools);
  final view = await tools.host.trip(), now = tools.host.now();
  final ahead = [
    if (view != null)
      for (final i in tripAsked('', view.plan, now))
        if (i.to ?? i.place case TripSpot(:final lat?, :final lng?)) (lat: lat, lng: lng),
  ];
  if (guideTopic(said, packs, at: await tools.host.position(), ahead: ahead) case final text?) return _only('$text\n\n${_fromGuide(language)}');
  final towns = {
    for (final p in packs)
      for (final n in [p.name, ...p.aliases]) ...n.toLowerCase().split(RegExp('[^a-z]+')),
  };
  // Another town's words are no answer about the one they name.
  final named = {for (final p in townsSaid(packs, said)) 'In ${p.name}, '};
  final hits = _close(said, [
    for (final p in await tools.host.searchGuide(said))
      if (named.isEmpty || named.any(p.startsWith)) p,
  ], towns);
  if (hits.isEmpty) return hasModel ? nothing() : null;
  return _only([...hits, _fromGuide(language)].join('\n\n'));
}

/// Talk, not a question about the world: nothing to look up.
final _chat = RegExp(
  r"\b(?:joke|poem|story|sing|bored|how are you|who are you|your name|what are you|can you (?:help|do)|what can you do|good night|bye|love you|kaise ho|kaisi ho|kya haal|"
  r"chutkula|kavita|shayari|translate|rewrite|caption|message to|write (?:me )?an?)\b|कैसे हो|कैसी हो|चुटकुला|कविता|शायरी|विनोद",
  caseSensitive: false,
);

final _aboutIt = RegExp(r'\b(?:about|tell me|describe|what is|kya hai|bata(?:o|iye)|ke baare)\b|क्या है|बताओ|बताइए|के बारे|माहिती|सांगा', caseSensitive: false);

String notInGuides(String language) => _by(
  language,
  'I found nothing about this in the guides on your phone. With internet I can look it up.',
  'आपके फ़ोन की गाइड में इसके बारे में कुछ नहीं है। इंटरनेट मिलने पर मैं ढूँढ सकता हूँ।',
  'Aapke phone ki guides mein iske baare mein kuch nahi hai. Internet milne par main dhoondh sakta hoon.',
);

const _monthNames = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// The guide's own statements, places of a kind as a card.
Future<Alone> _said(GuideFound found, List<CityPack> packs, String language, AssistantTools tools) async {
  final said = found.said, list = found.places, first = found.notes.first;
  // Scores, tomorrow's rain, a train's delay: nothing a guide holds or a model could write.
  if (first.part == 'online') return _only('${first.text}.', nothing: true);
  final seen = [for (final n in said) ?n.seen]..sort();
  final when_ = switch (seen.lastOrNull?.split('-')) {
    [final y, final m] when int.tryParse(m) != null => ', ${_monthNames[(int.parse(m) - 1).clamp(0, 11)]} $y',
    _ => '',
  };
  final from = first.cityId == everywhere
      ? _by(language, '_From the travel basics for India on your phone._', '_आपके फ़ोन में रखी भारत यात्रा की ज़रूरी बातों से।_', '_Aapke phone mein rakhi India travel basics se._')
      : _by(language, '_From the ${first.town} guide on your phone${when_}._', '_आपके फ़ोन की ${first.town} गाइड से${when_}।_', '_Aapke phone ki ${first.town} guide se${when_}._');
  final cards = <Map<String, Object?>>[];
  String? names;
  if (list != null) {
    final at = await tools.host.position();
    final pack = packs.where((p) => p.id == list.cityId).firstOrNull;
    final places = [
      for (final id in list.of)
        if (pack?.places.where((p) => p.id == id && p.lat != null && p.lng != null).firstOrNull case final p?)
          NearPlace(
            name: p.name,
            lat: p.lat!,
            lng: p.lng!,
            metres: at == null ? null : (distanceKm(at.lat, at.lng, p.lat!, p.lng!) * 1000).round(),
            hours: p.field('hours') ?? p.hours,
          ),
    ];
    // From another town the way there says nothing; the list itself says how far they are from the centre.
    if (places.length > 2 && places.every((p) => (p.metres ?? 1 << 30) < 40000)) {
      cards.add(nearCard(NearKind.sight, places));
      if (said.isEmpty) names = '**${list.head}**';
    } else {
      final [label, ...rest] = list.text.split(': ');
      names = rest.isEmpty ? list.text : '**$label**\n\n${[for (final n in rest.join(': ').split(', ')) '- $n'].join('\n')}';
    }
  }
  // Of several places or parts each line says which.
  final heads = {for (final n in said) n.head}, mixed = heads.length > 1;
  String line(GuideNote n) => mixed ? _withHead(n, language) : _whole(n, language);
  final maybe = found.sure ? null : _by(language, 'The closest the guide comes to this:', 'गाइड में इसके सबसे क़रीब यह है:', 'Guide mein iske sabse kareeb yeh hai:');
  return _only(
    [
      ?maybe,
      if (said.isNotEmpty && !mixed && !said.every(_named)) '**${said.first.head}**',
      if (said.length == 1) line(said.first) else if (said.isNotEmpty) [for (final n in said) '- ${line(n)}'].join('\n'),
      ?names,
      from,
    ].join('\n\n'),
    more: true,
    // Places of the kind they ask for are the answer.
    sure: found.sure || said.isEmpty,
    further: found.further.isNotEmpty,
    cards: cards,
  );
}

/// The place or part is in the statement itself.
bool _named(GuideNote n) => n.head == n.town || n.text.toLowerCase().contains(n.head.toLowerCase());

String _withHead(GuideNote n, String language) => '${_named(n) ? '' : '**${n.head}:** '}${_whole(n, language)}';

/// What else the guide says to [said], in its own words, under what already stands there; empty when that was all.
Future<String> guideGoesOnWith(String said, String language, AssistantTools tools) async {
  final rest = (await askGuides(said, tools.host))?.further ?? const [];
  if (rest.isEmpty) return '';
  return [
    '**${_by(language, 'Also in the guide', 'गाइड में और भी', 'Guide mein aur bhi')}**',
    [for (final n in rest) '- ${_withHead(n, language)}'].join('\n'),
  ].join('\n\n');
}

/// A sentence ends like one; "10 AM to 5 PM" is none.
String _ended(String s) => s.length > 40 && RegExp(r'[\p{L}\d)]$', unicode: true).hasMatch(s) ? '$s.' : s;

String _whole(GuideNote n, String language) => n.vary ? '${_ended(n.text)} ${_by(language, '(others say something else)', '(कहीं और अलग लिखा है)', '(kahin aur alag likha hai)')}' : _ended(n.text);

final _nouns = RegExp(r'\b(?:temple|fort|museum|palace|church|mosque|statue|garden|lake|beach|park|market)\b', caseSensitive: false);
final _nounsHindi = {
  'temple': RegExp(r'\b(?:mandir|devala?ya?)\b|मंदिर|मन्दिर|देऊळ', caseSensitive: false),
  'fort': RegExp(r'\b(?:[kq]il[ae]|gad)\b|किल', caseSensitive: false),
  'palace': RegExp(r'\b(?:mahal|rajwada)\b|महल|राजवाड', caseSensitive: false),
  'mosque': RegExp(r'\bmasjid\b|मस्जिद', caseSensitive: false),
  'garden': RegExp(r'\b(?:bagh?|udyan|bagicha)\b|बाग|उद्यान', caseSensitive: false),
  'lake': RegExp(r'\b(?:jheel|talab|talao)\b|झील|तालाब|तलाव', caseSensitive: false),
};

/// The sight they stand at: the kind they name, then the one the guide tells most about. The nearest dot is often only a statue in its yard.
/// "Who built this temple" with the name of the temple they stand at; anything else as it was said.
Future<String> byName(String said, ToolHost host) async {
  if (!_thisPlace.hasMatch(said) || !_wants.hasMatch(said)) return said;
  final packs = await host.packs(), at = await host.position();
  if (at == null || placeSaid(packs, said) != null) return said;
  final place = _standingAt(packs, at, said);
  return place == null ? said : said.replaceFirst(_pointing, place.name);
}

PackPlace? _standingAt(List<CityPack> packs, LatLng at, String said) {
  final noun = _nouns.firstMatch(said)?[0]?.toLowerCase() ?? _nounsHindi.entries.where((e) => e.value.hasMatch(said)).firstOrNull?.key;
  final near = [
    for (final g in guidePlacesNear(packs, at, withinKm: 0.6, n: 20))
      if (g.place.about != null) g.place,
  ];
  int named(PackPlace p) => noun != null && p.name.toLowerCase().contains(noun) ? 100000 : 0;
  near.sort((a, b) => (named(b) + tells(b)).compareTo(named(a) + tells(a)));
  return near.firstOrNull;
}

/// One place of the guide: the line they ask for, else what it is, with its tour a tap away.
Future<Alone?> _ofPlace(PackPlace place, String said, String language, AssistantTools tools) async {
  final asked = [for (final (words, field) in _fields) if (words.hasMatch(said)) field];
  final told = {for (final f in asked) f: place.field(f) ?? (f == 'hours' ? place.hours : null)};
  final about = place.about;
  if (about == null && told.values.nonNulls.isEmpty && asked.isEmpty) return null;
  if (place.tour != null) await tools.runShown(FunctionCallResponse(name: 'guide_me', args: {'place': place.name}));
  String name(String field) => switch (_fieldNames[field]!) {
    (final en, final hi, final hinglish) => _by(language, en, hi, hinglish),
  };
  return _only(
    [
      '**${place.name}**',
      for (final MapEntry(key: field, :value) in told.entries)
        value != null
            ? '**${name(field)}:** $value'
            : '**${name(field)}:** ${_by(language, 'the guide on your phone does not say.', 'आपके फ़ोन की गाइड में नहीं लिखा है।', 'aapke phone ki guide mein nahi likha hai.')}',
      if (asked.isEmpty || told.values.nonNulls.isEmpty) ?about,
      if (asked.isEmpty)
        if (place.list('highlights') case final all when all.isNotEmpty) [for (final h in all.take(3)) '- $h'].join('\n'),
      _fromGuide(language),
    ].join('\n\n'),
  );
}
