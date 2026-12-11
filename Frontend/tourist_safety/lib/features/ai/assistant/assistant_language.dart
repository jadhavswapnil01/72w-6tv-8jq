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

  static const _hinglishWords = {
    'kya',
    'hai',
    'hain',
    'kaise',
    'kahan',
    'kaha',
    'nahi',
    'nahin',
    'mujhe',
    'mera',
    'meri',
    'aap',
    'tum',
    'paas',
    'chahiye',
    'batao',
    'bataiye',
    'kripya',
    'kitna',
    'kitne',
    'abhi',
    'raat',
    'ghar',
    'madad',
    'accha',
    'thik',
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
    final hits = words.where(_hinglishWords.contains).length;
    if (hits >= 2) return hinglish;
    return english;
  }

  /// A line for the model's instructions, or null for English. Devanagari is shared by Hindi,
  /// Marathi and Nepali, so the model is told to answer in whichever the traveller wrote.
  String? get instruction {
    if (isEnglish) return null;
    if (code == 'hi-Latn')
      return 'Reply in simple Hinglish (Hindi written in English letters), the way the traveller wrote.';
    if (code == 'hi')
      return 'Reply in the language and script the traveller wrote in (Hindi, Marathi or Nepali), in simple words.';
    return 'Reply in $name, in simple words. Keep numbers and place names recognisable.';
  }
}
