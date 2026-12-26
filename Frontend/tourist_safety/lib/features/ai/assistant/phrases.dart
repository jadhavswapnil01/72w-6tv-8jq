// lib/features/ai/assistant/phrases.dart
//
// A dozen sentences in the languages of India, on the phone from the start: offline is when somebody stands in a village and needs them,
// and a small model makes words up.
import '../../guide/city_pack.dart';
import 'assistant_tool_data.dart' show LatLng;

/// What can be said, with the words that ask for it, and how it is called in English.
final _wishes = <(RegExp, String)>[
  (_words(r'thanks?|thank you|dhanyavaa?d|shukriya|धन्यवाद|शुक्रिया'), 'Thank you'),
  (_words(r"sorry|excuse me|maaf|माफ़|माफ"), 'Sorry, excuse me'),
  (_words(r"don'?t understand|not understand|samajh|समझ"), 'I do not understand'),
  (_words(r'how much|price|cost|kitne ka|kitna|कितने का|कितना'), 'How much is it?'),
  (_words(r'toilet|washroom|bathroom|restroom|शौचालय|टॉयलेट'), 'Where is the toilet?'),
  (_words(r'vegetarian|veg|pure veg|shakahari|शाकाहारी'), 'I am vegetarian'),
  (_words(r'spicy|spice|chill?i|mirch|teekha|मिर्च|तीखा'), 'Less spicy'),
  (_words(r'water|paa?ni|पानी'), 'Water'),
  (_words(r'doctor|डॉक्टर'), 'I need a doctor'),
  (_words(r'help|madad|मदद'), 'Please help!'),
  (_words(r'stop|roko|rok|रोको|रोकिए'), 'Stop here'),
  (_words(r'hello|hi|greet\w*|good morning|namaste|नमस्ते'), 'Hello'),
];

RegExp _words(String any) => RegExp('(?:^|[^\\p{L}\\p{M}])(?:$any)(?:\$|[^\\p{L}\\p{M}])', caseSensitive: false, unicode: true);

/// Each language: its name, the words it is named by, the states it is spoken in, and the sentences in its script with how they sound.
typedef _Tongue = ({String name, RegExp named, Set<String> states, Map<String, (String, String)> says});

final _tongues = <String, _Tongue>{
  'kn': (
    name: 'Kannada',
    named: _words('kannada|kannad|कन्नड़|कन्नड'),
    states: {'karnataka'},
    says: {
      'Thank you': ('ಧನ್ಯವಾದ', 'Dhanyavaada'),
      'Sorry, excuse me': ('ಕ್ಷಮಿಸಿ', 'Kshamisi'),
      'I do not understand': ('ನನಗೆ ಅರ್ಥವಾಗಲಿಲ್ಲ', 'Nanage arthavaagalilla'),
      'How much is it?': ('ಇದಕ್ಕೆ ಎಷ್ಟು?', 'Idakke eshtu?'),
      'Where is the toilet?': ('ಶೌಚಾಲಯ ಎಲ್ಲಿದೆ?', 'Shauchaalaya ellide?'),
      'I am vegetarian': ('ನಾನು ಸಸ್ಯಾಹಾರಿ', 'Naanu sasyaahaari'),
      'Less spicy': ('ಖಾರ ಕಡಿಮೆ ಇರಲಿ', 'Khaara kadime irali'),
      'Water': ('ನೀರು', 'Neeru'),
      'I need a doctor': ('ನನಗೆ ಡಾಕ್ಟರ್ ಬೇಕು', 'Nanage doctor beku'),
      'Please help!': ('ಸಹಾಯ ಮಾಡಿ!', 'Sahaaya maadi!'),
      'Stop here': ('ಇಲ್ಲಿ ನಿಲ್ಲಿಸಿ', 'Illi nillisi'),
      'Hello': ('ನಮಸ್ಕಾರ', 'Namaskaara'),
    },
  ),
  'ta': (
    name: 'Tamil',
    named: _words('tamil(?! nadu)|तमिल(?! नाडु)'),
    states: {'tamil nadu', 'puducherry'},
    says: {
      'Thank you': ('நன்றி', 'Nandri'),
      'Sorry, excuse me': ('மன்னிக்கவும்', 'Mannikkavum'),
      'I do not understand': ('எனக்குப் புரியவில்லை', 'Enakku puriyavillai'),
      'How much is it?': ('இது எவ்வளவு?', 'Idhu evvalavu?'),
      'Where is the toilet?': ('கழிவறை எங்கே இருக்கிறது?', 'Kazhivarai enge irukkiradhu?'),
      'I am vegetarian': ('நான் சைவம்', 'Naan saivam'),
      'Less spicy': ('காரம் குறைவாக', 'Kaaram kuraivaaga'),
      'Water': ('தண்ணீர்', 'Thanneer'),
      'I need a doctor': ('எனக்கு டாக்டர் வேண்டும்', 'Enakku doctor vendum'),
      'Please help!': ('உதவி வேண்டும்!', 'Udhavi vendum!'),
      'Stop here': ('இங்கே நிறுத்துங்கள்', 'Inge niruththungal'),
      'Hello': ('வணக்கம்', 'Vanakkam'),
    },
  ),
  'te': (
    name: 'Telugu',
    named: _words('telugu|तेलुगु|तेलुगू'),
    states: {'telangana', 'andhra pradesh'},
    says: {
      'Thank you': ('ధన్యవాదాలు', 'Dhanyavaadaalu'),
      'Sorry, excuse me': ('క్షమించండి', 'Kshaminchandi'),
      'I do not understand': ('నాకు అర్థం కాలేదు', 'Naaku artham kaaledu'),
      'How much is it?': ('ఇది ఎంత?', 'Idi enta?'),
      'Where is the toilet?': ('టాయిలెట్ ఎక్కడ ఉంది?', 'Toilet ekkada undi?'),
      'I am vegetarian': ('నేను శాకాహారిని', 'Nenu shaakaahaarini'),
      'Less spicy': ('కారం తక్కువగా', 'Kaaram takkuvagaa'),
      'Water': ('నీళ్ళు', 'Neellu'),
      'I need a doctor': ('నాకు డాక్టర్ కావాలి', 'Naaku doctor kaavaali'),
      'Please help!': ('సహాయం చేయండి!', 'Sahaayam cheyandi!'),
      'Stop here': ('ఇక్కడ ఆపండి', 'Ikkada aapandi'),
      'Hello': ('నమస్కారం', 'Namaskaaram'),
    },
  ),
  'ml': (
    name: 'Malayalam',
    named: _words('malayalam|मलयालम'),
    states: {'kerala', 'lakshadweep'},
    says: {
      'Thank you': ('നന്ദി', 'Nanni'),
      'Sorry, excuse me': ('ക്ഷമിക്കൂ', 'Kshamikkoo'),
      'I do not understand': ('എനിക്ക് മനസ്സിലായില്ല', 'Enikku manassilaayilla'),
      'How much is it?': ('വില എത്ര?', 'Vila ethra?'),
      'Where is the toilet?': ('ടോയ്‌ലറ്റ് എവിടെയാണ്?', 'Toilet evideyaanu?'),
      'I am vegetarian': ('ഞാൻ വെജിറ്റേറിയൻ ആണ്', 'Njaan vegetarian aanu'),
      'Less spicy': ('എരിവ് കുറച്ച്', 'Erivu kurachu'),
      'Water': ('വെള്ളം', 'Vellam'),
      'I need a doctor': ('എനിക്ക് ഡോക്ടറെ കാണണം', 'Enikku doctore kaananam'),
      'Please help!': ('സഹായിക്കൂ!', 'Sahaayikkoo!'),
      'Stop here': ('ഇവിടെ നിർത്തൂ', 'Ivide nirththoo'),
      'Hello': ('നമസ്കാരം', 'Namaskaaram'),
    },
  ),
  'mr': (
    name: 'Marathi',
    named: _words('marathi|मराठी'),
    states: {'maharashtra', 'goa'},
    says: {
      'Thank you': ('धन्यवाद', 'Dhanyavaad'),
      'Sorry, excuse me': ('माफ करा', 'Maaf karaa'),
      'I do not understand': ('मला समजत नाही', 'Malaa samajat naahi'),
      'How much is it?': ('हे कितीला आहे?', 'He kitilaa aahe?'),
      'Where is the toilet?': ('शौचालय कुठे आहे?', 'Shauchaalay kuthe aahe?'),
      'I am vegetarian': ('मी शाकाहारी आहे', 'Mi shaakaahaari aahe'),
      'Less spicy': ('कमी तिखट', 'Kami tikhat'),
      'Water': ('पाणी', 'Paani'),
      'I need a doctor': ('मला डॉक्टर हवा आहे', 'Malaa doctor havaa aahe'),
      'Please help!': ('मदत करा!', 'Madat karaa!'),
      'Stop here': ('इथे थांबा', 'Ithe thaambaa'),
      'Hello': ('नमस्कार', 'Namaskaar'),
    },
  ),
  'hi': (
    name: 'Hindi',
    named: _words('hindi|हिंदी|हिन्दी'),
    states: {
      'delhi', 'uttar pradesh', 'uttarakhand', 'himachal pradesh', 'rajasthan', 'madhya pradesh', 'bihar', 'jharkhand', 'chhattisgarh', 'haryana', //
    },
    says: {
      'Thank you': ('धन्यवाद', 'Dhanyavaad'),
      'Sorry, excuse me': ('माफ़ कीजिए', 'Maaf kijiye'),
      'I do not understand': ('मुझे समझ नहीं आया', 'Mujhe samajh nahin aaya'),
      'How much is it?': ('यह कितने का है?', 'Yeh kitne ka hai?'),
      'Where is the toilet?': ('शौचालय कहाँ है?', 'Shauchaalay kahaan hai?'),
      'I am vegetarian': ('मैं शाकाहारी हूँ', 'Main shaakaahaari hoon'),
      'Less spicy': ('मिर्च कम', 'Mirch kam'),
      'Water': ('पानी', 'Paani'),
      'I need a doctor': ('मुझे डॉक्टर चाहिए', 'Mujhe doctor chaahiye'),
      'Please help!': ('मदद कीजिए!', 'Madad kijiye!'),
      'Stop here': ('यहाँ रोकिए', 'Yahaan rokiye'),
      'Hello': ('नमस्ते', 'Namaste'),
    },
  ),
  'bn': (
    name: 'Bengali',
    named: _words('bengali|bangla|बंगाली|बांग्ला'),
    states: {'west bengal', 'tripura'},
    says: {
      'Thank you': ('ধন্যবাদ', 'Dhonnobaad'),
      'Sorry, excuse me': ('মাফ করবেন', 'Maaf korben'),
      'I do not understand': ('আমি বুঝতে পারছি না', 'Aami bujhte paarchhi naa'),
      'How much is it?': ('এটার দাম কত?', 'Etaar daam koto?'),
      'Where is the toilet?': ('শৌচাগার কোন দিকে?', 'Shouchaagaar kon dike?'),
      'I am vegetarian': ('আমি নিরামিষ খাই', 'Aami niraamish khaai'),
      'Less spicy': ('ঝাল কম', 'Jhaal kom'),
      'Water': ('জল', 'Jol'),
      'I need a doctor': ('আমার ডাক্তার লাগবে', 'Aamaar daaktaar laagbe'),
      'Please help!': ('সাহায্য করুন!', 'Shaahaajjo korun!'),
      'Stop here': ('এখানে থামুন', 'Ekhaane thaamun'),
      'Hello': ('নমস্কার', 'Nomoshkaar'),
    },
  ),
  'gu': (
    name: 'Gujarati',
    named: _words('gujarati|गुजराती'),
    states: {'gujarat'},
    says: {
      'Thank you': ('આભાર', 'Aabhaar'),
      'Sorry, excuse me': ('માફ કરશો', 'Maaf karsho'),
      'I do not understand': ('મને સમજાતું નથી', 'Mane samjaatu nathi'),
      'How much is it?': ('આ કેટલાનું છે?', 'Aa ketlaanu chhe?'),
      'Where is the toilet?': ('શૌચાલય ક્યાં છે?', 'Shauchaalay kyaan chhe?'),
      'I am vegetarian': ('હું શાકાહારી છું', 'Hu shaakaahaari chhu'),
      'Less spicy': ('ઓછું તીખું', 'Ochhu tikhu'),
      'Water': ('પાણી', 'Paani'),
      'I need a doctor': ('મારે ડૉક્ટર જોઈએ છે', 'Maare doctor joie chhe'),
      'Please help!': ('મદદ કરો!', 'Madad karo!'),
      'Stop here': ('અહીં ઊભા રાખો', 'Ahi ubhaa raakho'),
      'Hello': ('નમસ્તે', 'Namaste'),
    },
  ),
  'pa': (
    name: 'Punjabi',
    named: _words('punjabi(?! bagh)|पंजाबी'),
    states: {'punjab', 'chandigarh'},
    says: {
      'Thank you': ('ਧੰਨਵਾਦ', 'Dhannvaad'),
      'Sorry, excuse me': ('ਮਾਫ਼ ਕਰਨਾ', 'Maaf karnaa'),
      'I do not understand': ('ਮੈਨੂੰ ਸਮਝ ਨਹੀਂ ਆਈ', 'Mainu samajh nahin aayi'),
      'How much is it?': ('ਇਹ ਕਿੰਨੇ ਦਾ ਹੈ?', 'Ih kinne daa hai?'),
      'Where is the toilet?': ('ਟਾਇਲਟ ਕਿੱਥੇ ਹੈ?', 'Toilet kitthe hai?'),
      'I am vegetarian': ('ਮੈਂ ਸ਼ਾਕਾਹਾਰੀ ਹਾਂ', 'Main shaakaahaari haan'),
      'Less spicy': ('ਮਿਰਚ ਘੱਟ', 'Mirch ghatt'),
      'Water': ('ਪਾਣੀ', 'Paani'),
      'I need a doctor': ('ਮੈਨੂੰ ਡਾਕਟਰ ਦੀ ਲੋੜ ਹੈ', 'Mainu daaktar di lor hai'),
      'Please help!': ('ਮਦਦ ਕਰੋ!', 'Madad karo!'),
      'Stop here': ('ਇੱਥੇ ਰੋਕੋ', 'Itthe roko'),
      'Hello': ('ਸਤਿ ਸ੍ਰੀ ਅਕਾਲ', 'Sat sri akaal'),
    },
  ),
  'or': (
    name: 'Odia',
    named: _words('odia|oriya|उड़िया|ओड़िया'),
    states: {'odisha', 'orissa'},
    says: {
      'Thank you': ('ଧନ୍ୟବାଦ', 'Dhanyabaad'),
      'Sorry, excuse me': ('କ୍ଷମା କରନ୍ତୁ', 'Khyamaa karantu'),
      'I do not understand': ('ମୁଁ ବୁଝିପାରୁନାହିଁ', 'Mun bujhipaarunaahin'),
      'How much is it?': ('ଏହାର ଦାମ କେତେ?', 'Ehaara daama kete?'),
      'Where is the toilet?': ('ଶୌଚାଳୟ କେଉଁଠି?', 'Shauchaalaya keunthi?'),
      'I am vegetarian': ('ମୁଁ ଶାକାହାରୀ', 'Mun shaakaahaari'),
      'Less spicy': ('ରାଗ କମ୍', 'Raaga kam'),
      'Water': ('ପାଣି', 'Paani'),
      'I need a doctor': ('ମୋର ଡାକ୍ତର ଦରକାର', 'Mora daaktara darakaar'),
      'Please help!': ('ସାହାଯ୍ୟ କରନ୍ତୁ!', 'Saahaajya karantu!'),
      'Stop here': ('ଏଠାରେ ରଖନ୍ତୁ', 'Ethaare rakhantu'),
      'Hello': ('ନମସ୍କାର', 'Namaskaar'),
    },
  ),
};

/// They ask how something is said, or end with "in Kannada".
final _saying = _words(
  r"how (?:do|can|should|to|would) .{0,12}(?:say|speak|ask|tell)|how to say|say|translate|word for|phrases?|teach me|learn|"
  r'(?:kaise|kya) (?:kehte|kahte|bolte|bolu|bolun|bolna|kahu|kahun)|(?:कैसे|क्या) (?:कहते|बोलते|बोलूँ|बोलूं|कहूँ|कहूं)|कसे म्हणतात|kase mhantat',
);
final _local = _words(r'local(?: language| people)?|here|yahan|यहाँ|यहां|इथे|ithe');

/// The answer to "how do I say thank you in Kannada", or null when that is not what they ask. Without a named language it is the one
/// spoken in the state of [packs] they are in.
String? phraseSaid(String said, {List<CityPack> packs = const [], LatLng? at}) {
  final says = _saying.hasMatch(said);
  var tongue = _tongues.values.where((t) => t.named.hasMatch(said)).firstOrNull;
  final ends = tongue != null && RegExp('\\bin ${tongue.name}\\W*\$', caseSensitive: false).hasMatch(said);
  if (!says && !ends) return null;
  if (tongue == null && _local.hasMatch(said) && at != null) {
    final state = packs.where((p) => p.covers(at.lat, at.lng)).map((p) => p.state?.toLowerCase()).nonNulls.firstOrNull;
    tongue = _tongues.values.where((t) => t.states.contains(state)).firstOrNull;
  }
  if (tongue == null) return null;
  final wish = _wishes.where((w) => w.$1.hasMatch(said)).firstOrNull?.$2;
  if (wish != null) {
    final (script, sound) = tongue.says[wish]!;
    return '**$script**\n\n$sound\n\n_$wish, in ${tongue.name}_';
  }
  // Something else to say needs a real translation; "teach me some Kannada" gets the useful ones.
  if (!RegExp(r'\b(?:phrases?|teach|learn|some|useful|basic|words?)\b', caseSensitive: false).hasMatch(said)) return null;
  return [
    '**Useful in ${tongue.name}**',
    [for (final MapEntry(key: en, value: (script, sound)) in tongue.says.entries) '- **$sound** ($script): $en'].join('\n'),
  ].join('\n\n');
}
