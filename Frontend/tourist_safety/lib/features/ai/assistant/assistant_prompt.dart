import 'dart:math' as math;

import '../rag/kb_chunker.dart';
import 'assistant_prefs.dart';
import 'assistant_router.dart';
import 'chat_memory.dart' show Exchange;

/// Rough characters per token for English prose; Indian-language text costs more, so it is
/// budgeted with [charsPerTokenIndic].
const _charsPerToken = 3.6;
const charsPerTokenIndic = 1.6;

/// Kept for code that still imports it; [PromptBudget.forContext] now decides the real budget.
const localContextBudgetChars = 2400;

/// How the room in a context window is shared. The old fixed 2400-character guide budget assumed a
/// 2048-token window; MediaPipe `.task` models may have only 1024, so budgets follow the real window.
class PromptBudget {
  const PromptBudget({
    required this.guideChars,
    required this.historyChars,
    required this.notesChars,
    required this.questionChars,
  });

  final int guideChars;
  final int historyChars;
  final int notesChars;
  final int questionChars;

  /// Budgets for [contextTokens], keeping [answerTokens] for the answer and ~15% slack. Text in
  /// an Indian script is costed at [charsPerTokenIndic] when [indic].
  factory PromptBudget.forContext(
    int contextTokens, {
    int answerTokens = 512,
    bool indic = false,
  }) {
    final promptTokens = math.max(
      256,
      ((contextTokens - answerTokens) * 0.85).floor(),
    );
    final cpt = indic ? charsPerTokenIndic : _charsPerToken;
    final chars = (promptTokens * cpt).floor();
    return PromptBudget(
      guideChars: (chars * 0.40).floor(),
      historyChars: (chars * 0.22).floor(),
      notesChars: (chars * 0.18).floor().clamp(160, 700),
      questionChars: (chars * 0.20).floor().clamp(200, 1000),
    );
  }

  /// What the old code used for a 2048-token window.
  static const standard = PromptBudget(
    guideChars: 2400,
    historyChars: 900,
    notesChars: 600,
    questionChars: 700,
  );
}

/// Instructions for the on-device model. [where] is `Whereabouts.sentence`; [notes] are private facts about the
/// traveller (health, trip), from `UserContext.notes`; [languageInstruction] from `AssistantLanguage.instruction`.
///
/// The text is sized to the model: a [compact] prompt (a small context window) keeps only what a
/// small model needs, [tools] adds the rules for using them, and [style] says how long to answer.
String localSystemPrompt({
  String? where,
  String? notes,
  String? languageInstruction,
  bool tools = false,
  AnswerStyle style = AnswerStyle.balanced,
  bool compact = false,
  bool photos = false,
  bool small = false,
  bool noted = false,
}) => small && !photos && noted
    // What to do with the notes stands behind them, in [localPrompt]. Where they are stays out: it took that for the town the notes are about.
    ? ['You are Saarthi, a friendly travel companion in India.', ?languageInstruction].join(' ')
    : small && photos
    // Tried with 18 questions about signs, menus, boards and views: told more than this, a small model adds lists nobody asked for.
    ? [
        'You are Saarthi, a friendly travel companion in India. The traveller sent a photo. Answer their question from what the photo shows, in one or two short sentences. '
            'Read text and numbers exactly as they stand on it.',
        ?languageInstruction,
      ].join(' ')
    : small
    // Every line costs a slow phone seconds before the first word, and a small model follows few of them.
    ? [
        'You are Saarthi, a friendly travel companion in India. Answer in one or two short sentences.',
        'Use what you know about India in general. Never make up hotel names, prices, opening hours, train times or phone numbers: those need internet.',
        ?where,
        if (notes != null && notes.isNotEmpty) notes,
        ?languageInstruction,
      ].join(' ')
    : [
  'You are Saarthi, a friendly travel companion for people travelling in India: places to see, food, customs, plans, getting around, and staying safe.',
  'To a greeting or thanks, reply in one or two warm sentences, without lists or safety advice. Bring up safety only when asked or when something is wrong.',
  ?where,
  if (notes != null && notes.isNotEmpty) notes,
  switch (style) {
    AnswerStyle.brief => 'Answer in one or two short sentences.',
    AnswerStyle.balanced =>
      'Answer in plain language, in a few short sentences or a short list.',
    AnswerStyle.detailed =>
      'Answer in plain language with the useful detail, as a short list or short paragraphs.',
  },
  if (photos)
    'The traveller attached photos. Look at them and answer about what they show: what it is, any text on it, and anything unsafe. Say so if the photo is unclear.',
  if (noted)
    'The notes of the city guide were picked for this question. Take facts, names and numbers from them exactly as they stand there, and leave out notes that do not answer it. Never add a price, an hour, a distance or a ticket rule that is not in them. Where they do not answer the question, say that in a few words first.'
  else if (!compact)
    'Use the city guide notes when they help. If you are not sure, say so instead of guessing.',
  if (!compact)
    'Take earlier messages of the conversation into account when the question refers to them.',
  if (tools)
    'You can use tools. Look facts up with search_city_guide, and read the trip plan with get_my_trip, instead of guessing. Tools that call, open the map, share, remind or open a screen only show the traveller a button: say "tap the button" and never claim it was done. Call someone only when the traveller asks. At a museum, temple or other sight, use guide_me and answer as their guide.',
  'In an emergency, tell them to call 112, or to hold the SOS button in this app.',
  ?languageInstruction,
].join(' ');

/// What was said before, as far as it has to do with [question]: whole exchanges, the best one first, within [letters]. Of a long answer the
/// [most] statements that share most with the question; 0 takes all of it.
String talkBlock(List<Exchange> said, String question, int letters, {int most = 3}) {
  final out = StringBuffer();
  for (final e in said) {
    final asked = e.asked.length > 240 ? '${e.asked.substring(0, 239)}…' : e.asked;
    var part = 'Traveller: $asked\nSaarthi: ${(most == 0 ? e.answered : e.about(question, most: most)).join(' ')}\n';
    if (out.isNotEmpty && out.length + part.length > letters) break;
    if (part.length > letters) part = '${part.substring(0, letters - 1).trimRight()}…\n';
    out.write(part);
  }
  return out.toString();
}

/// The beginning and the end of a [text] that is too long: people paste a page and write their question above or below it.
String cutMiddle(String text, int letters) {
  if (text.length <= letters) return text;
  int space(int from) => text.indexOf(' ', from).clamp(from, math.min(from + 30, text.length));
  final head = text.substring(0, text.lastIndexOf(' ', letters ~/ 2).clamp(letters ~/ 3, letters ~/ 2)), tail = text.substring(space(text.length - letters ~/ 2));
  return '${head.trimRight()} … ${tail.trimLeft()}';
}

/// The conversation so far, newest turns first kept, oldest dropped until it fits [maxChars]. A long
/// answer is shortened (its start carries the point); a question is kept nearly whole.
String historyBlock(List<HistoryTurn> history, int maxChars) {
  if (history.isEmpty || maxChars < 80) return '';
  final lines = <String>[];
  var used = 0;
  for (final t in history.reversed) {
    final limit = t.user ? 240 : 320;
    var text = t.text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.length > limit)
      text = '${text.substring(0, limit - 1).trimRight()}…';
    final line = '${t.user ? 'Traveller' : 'Saarthi'}: $text';
    if (used + line.length + 1 > maxChars) break;
    lines.add(line);
    used += line.length + 1;
  }
  if (lines.isEmpty) return '';
  return 'Conversation so far:\n${lines.reversed.join('\n')}\n\n';
}

/// The question with the earlier conversation and the most relevant guide passages before it,
/// whole passages only, within [budget].
String localPrompt(
  String question,
  List<KbChunk> passages, {
  List<HistoryTurn> history = const [],
  PromptBudget budget = PromptBudget.standard,
  bool small = false,
  bool sure = true,
  String talk = '',
}) {
  final q = question.trim();
  final notes = StringBuffer();
  var n = 0;
  for (final p in passages) {
    // Statements found by meaning come as one list ([GuideFound.forModel]), already cut to size.
    final line = p.id == 'found' ? '${p.text}\n' : '[${n + 1}] ${p.text}\n';
    if (notes.length + line.length > budget.guideChars) break;
    notes.write(line);
    n++;
  }
  final past = '${talk.isEmpty ? '' : 'Earlier in this chat:\n$talk\n'}${historyBlock(history, budget.historyChars)}';
  final guide = n == 0 ? '' : 'Notes from the city guide:\n$notes\n';
  if (past.isEmpty && guide.isEmpty) return q;
  // Four models with 42 questions about a long chat and 10 about what was never said in it: the first wording had 29 to 36 right, the second
  // 9 to 34, but only the second one kept them from making up what is not there.
  if (small && guide.isEmpty && talk.isNotEmpty) {
    if (sure) return '${past}Answer this question in one or two short sentences, only with facts from the chat above: $q';
    return '${past}The traveller asks now: $q\nAnswer in one or two short sentences, only with facts from the chat above. If it is not in there, answer: We have not talked about this.';
  }
  // Six small models with 36 questions each: told so at the end, after few notes, every one of them kept to the notes best.
  // Where the notes may not answer it, the way out has to be offered: it takes two more right answers of 26 along, and nearly all wrong ones.
  if (small && guide.isNotEmpty) {
    return sure
        ? '$past${guide}Answer this question in one or two short sentences, only with facts from these notes: $q'
        : '$past${guide}Question: $q\nAnswer in one or two short sentences, only with facts from these notes. If they say nothing about it, answer: The guide does not say this.';
  }
  return '$past${guide}Question: $q';
}
