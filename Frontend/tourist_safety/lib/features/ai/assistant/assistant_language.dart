/// The language a traveller is writing in, guessed from the script (and, for Latin-script Hindi,
/// a few very common words). Small on-device models answer in English unless told otherwise, and
/// are weak in Indian languages, so the instruction is explicit and short.
class AssistantLanguage {
  const AssistantLanguage(this.code, this.name, {this.speechLocale});

  final String code;
  final String name;

  /// Locale id for speech recognition and speech output.
  final String? speechLocale;

  bool get isEnglish => code == 'en';

  static const english = AssistantLanguage(
    'en',
    'English',
    speechLocale: 'en-IN',
  );
  static const hindi = AssistantLanguage('hi', 'Hindi', speechLocale: 'hi-IN');
  static const hinglish = AssistantLanguage(
    'hi-Latn',
    'Hinglish (Hindi in Latin letters)',
    speechLocale: 'hi-IN',
  );

  static const marathi = AssistantLanguage('mr-Latn', 'Marathi in Latin letters', speechLocale: 'mr-IN');

  static const _scripts = <(int, int, AssistantLanguage)>[
    (0x0900, 0x097F, hindi), // Devanagari (Hindi; Marathi and Nepali share it)
    (0x0980, 0x09FF, AssistantLanguage('bn', 'Bengali', speechLocale: 'bn-IN')),
    (0x0A00, 0x0A7F, AssistantLanguage('pa', 'Punjabi', speechLocale: 'pa-IN')),
    (
      0x0A80,
      0x0AFF,
      AssistantLanguage('gu', 'Gujarati', speechLocale: 'gu-IN'),
    ),
    (0x0B00, 0x0B7F, AssistantLanguage('or', 'Odia', speechLocale: 'or-IN')),
    (0x0B80, 0x0BFF, AssistantLanguage('ta', 'Tamil', speechLocale: 'ta-IN')),
    (0x0C00, 0x0C7F, AssistantLanguage('te', 'Telugu', speechLocale: 'te-IN')),
    (0x0C80, 0x0CFF, AssistantLanguage('kn', 'Kannada', speechLocale: 'kn-IN')),
    (
      0x0D00,
      0x0D7F,
      AssistantLanguage('ml', 'Malayalam', speechLocale: 'ml-IN'),
    ),
    (0x0600, 0x06FF, AssistantLanguage('ur', 'Urdu', speechLocale: 'ur-IN')),
  ];

  // Words no English sentence has; "main", "to", "the", "hi" would be taken for the other language.
  static const _hinglishWords = {
    'kya', 'hai', 'hain', 'hu', 'hoon', 'tha', 'thi', 'kaise', 'kaisa', 'kaisi', 'kahan', 'kaha', 'kidhar', 'idhar', //
    'udhar', 'yahan', 'yaha', 'wahan', 'waha', 'nahi', 'nahin', 'mujhe', 'mujko', 'muje', 'mera', 'meri', 'mere', //
    'hum', 'hume', 'hame', 'humko', 'humara', 'hamara', 'hamare', 'apna', 'apne', 'apni', 'aap', 'aapka', 'tum', //
    'tumhara', 'tera', 'teri', 'paas', 'chahiye', 'chaiye', 'batao', 'bataiye', 'bata', 'btao', 'kripya', 'kitna', //
    'kitne', 'kitni', 'kab', 'kabhi', 'abhi', 'aaj', 'parso', 'subah', 'shaam', 'raat', 'dopahar', 'ghar', 'madad', //
    'accha', 'acha', 'achha', 'acche', 'thik', 'theek', 'sahi', 'galat', 'bhai', 'yaar', 'khana', 'khane', 'peena', //
    'pani', 'paani', 'bhook', 'bhookh', 'lagi', 'laga', 'lagao', 'gaya', 'gayi', 'gaye', 'jana', 'jaana', 'jao', //
    'jaye', 'jau', 'jaunga', 'jaungi', 'jaenge', 'jayenge', 'aana', 'aao', 'aaye', 'aaya', 'raha', 'rahe', 'rahi', //
    'rahenge', 'karo', 'karna', 'kar', 'karke', 'karenge', 'kiya', 'dena', 'dedo', 'dijiye', 'lena', 'lelo', 'lenge', //
    'leke', 'liye', 'milega', 'milegi', 'milenge', 'mila', 'rukna', 'ruk', 'ruko', 'utarna', 'utar', 'pahuchte', //
    'pahucha', 'pahuche', 'pahuch', 'pahuchna', 'pahuchunga', 'pahunch', 'pahunchte', 'pahunchna', 'pahunche', //
    'bajana', 'bajao', 'bajna', 'yaad', 'dilana', 'dilao', 'dila', 'dikhao', 'dikha', 'dekho', 'dekhna', 'dekhne', //
    'sasta', 'sasti', 'mehnga', 'zyada', 'jyada', 'bahut', 'bohot', 'thoda', 'thodi', 'aur', 'lekin', 'magar', //
    'kyun', 'kyu', 'kyunki', 'kaun', 'kaunsa', 'konsa', 'kaunsi', 'konsi', 'wala', 'wali', 'wale', 'ka', 'ki', 'ke', //
    'ko', 'se', 'mein', 'tak', 'bhi', 'sirf', 'phir', 'agar', 'toh', 'nikalna', 'nikal', 'nikle', 'nikalu', 'khula', //
    'khuli', 'khule', 'kholo', 'baje', 'gaadi', 'gadi', 'rasta', 'raasta', 'mandir', 'dost', 'sab', 'sabse', 'kuch', //
    'koi', 'jaisa', 'aisa', 'jaldi', 'hota', 'hoti', 'hote', 'hoga', 'hogi', 'honge', 'sakta', 'sakte', 'sakti',
  };

  static const _marathiWords = {
    'kuthe', 'kuthli', 'kuthla', 'aahe', 'ahe', 'aahet', 'ahet', 'ahot', 'kay', 'kasa', 'kashi', 'kase', 'mala', //
    'amhala', 'aamhala', 'tumhi', 'aamhi', 'amhi', 'pahije', 'pahijet', 'havay', 'nahiye', 'jaycha', 'jaychay', //
    'jayche', 'jaaycha', 'kiti', 'kadhi', 'sanga', 'dakhva', 'dakhav', 'javal', 'jawal', 'udya', 'ratri', 'sakali', //
    'sandhyakali', 'jevan', 'jevayla', 'tithe', 'ithe', 'ikde', 'tikde', 'mhanje', 'aani', 'khup', 'nako', 'zala', //
    'jhala', 'milel', 'yeil', 'jail',
  };

  /// The language of [text]; English when unsure.
  static AssistantLanguage detect(String text) {
    final counts = <AssistantLanguage, int>{};
    var letters = 0;
    for (final r in text.runes) {
      if (r < 0x80) {
        if ((r >= 0x41 && r <= 0x5A) || (r >= 0x61 && r <= 0x7A)) letters++;
        continue;
      }
      for (final (from, to, lang) in _scripts) {
        if (r >= from && r <= to) {
          counts[lang] = (counts[lang] ?? 0) + 1;
          break;
        }
      }
    }
    if (counts.isNotEmpty) {
      final best = counts.entries.reduce((a, b) => a.value >= b.value ? a : b);
      // A few foreign words in an English sentence do not change the language.
      if (best.value >= 3 || best.value > letters) return best.key;
    }
    final words = text.toLowerCase().split(RegExp('[^a-z]+'));
    // Two of them, or one in a message of a few words ("hotel chahiye").
    int found(Set<String> of) => words.where(of.contains).length;
    final few = words.where((w) => w.isNotEmpty).length <= 4 ? 1 : 2, hi = found(_hinglishWords), mr = found(_marathiWords);
    if (mr >= few && mr >= hi) return marathi;
    if (hi + mr >= few) return hinglish;
    return english;
  }

  /// A line for the model's instructions, or null for English. Devanagari is shared by Hindi,
  /// Marathi and Nepali, so the model is told to answer in whichever the traveller wrote.
  String? get instruction {
    if (isEnglish) return null;
    if (code == 'hi-Latn')
      return 'Reply in simple Hinglish (Hindi written in English letters), the way the traveller wrote.';
    if (code == 'mr-Latn') return 'Reply in simple Marathi written in English letters, the way the traveller wrote.';
    if (code == 'hi')
      return 'Reply in the language and script the traveller wrote in (Hindi, Marathi or Nepali), in simple words.';
    return 'Reply in $name, in simple words. Keep numbers and place names recognisable.';
  }
}
