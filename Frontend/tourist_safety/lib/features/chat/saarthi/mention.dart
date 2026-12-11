import '../mentions.dart' show mentionMark;

/// `@saarthi` chosen from the suggestions (marked), as a word of its own, in any case (the
/// backend uses the same rule). Typed out by hand it is not a mention.
final _mention = RegExp(
  r'(?<![\w.])@'
  '$mentionMark'
  r'saarthi(?!\w)',
  caseSensitive: false,
);

bool mentionsSaarthi(String? text) => text != null && _mention.hasMatch(text);
