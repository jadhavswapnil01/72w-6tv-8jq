import 'assistant_models.dart';
import 'assistant_router.dart';

/// A conversation as plain text, for copying or sharing.
String conversationAsText(String title, List<AssistantMessage> messages) {
  final out = StringBuffer('Saarthi chat: $title\n');
  for (final m in messages) {
    if (m.text.trim().isEmpty) continue;
    final who = m.fromUser ? 'You' : 'Saarthi';
    final note = !m.fromUser && m.source == AnswerSource.local
        ? ' (answered on this phone)'
        : '';
    out
      ..writeln()
      ..writeln('$who$note:')
      ..writeln(m.text.trim());
  }
  return out.toString();
}

/// Markdown stripped for speaking aloud.
String plainForSpeech(String markdown) => markdown
    .replaceAll(RegExp(r'```[\s\S]*?```'), ' ')
    .replaceAll(RegExp(r'[*_`#>]+'), '')
    .replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]+\)'), (m) => m[1]!)
    .replaceAll(RegExp(r'^\s*[-+]\s+', multiLine: true), '')
    .replaceAll(RegExp(r'\n{2,}'), '\n')
    .trim();
