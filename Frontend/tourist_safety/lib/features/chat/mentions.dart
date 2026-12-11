/// @mentions while writing: who to suggest, and what choosing one puts in the message.
///
/// Only a mention chosen from the suggestions counts. Choosing one writes `@`, an invisible
/// [mentionMark], then the name; an `@name` typed out by hand has no mark and stays plain text
/// (Saarthi does not answer it, nobody is highlighted). The mark travels in the text itself, so
/// the server, Bluetooth and the phone's database carry it with no field of their own.
library;

import 'package:material_ui/material_ui.dart';

/// U+2060 WORD JOINER: invisible, and kept by fonts, copy and paste, and the wire.
const mentionMark = '\u2060';

/// Someone in a conversation.
class ChatPerson {
  const ChatPerson({required this.id, required this.name});

  final String id;
  final String name;
}

/// A suggestion: a member, or Saarthi (whose mention asks it to answer).
class MentionCandidate {
  const MentionCandidate._(this.id, this.name, this.saarthi);

  factory MentionCandidate.member(ChatPerson p) =>
      MentionCandidate._(p.id, p.name, false);

  static const assistant = MentionCandidate._(null, 'Saarthi', true);

  final String? id;
  final String name;
  final bool saarthi;

  /// What goes after the @: Saarthi as `saarthi`, the word the backend answers to.
  String get token => saarthi ? 'saarthi' : name;
}

typedef MentionAt = ({int start, String query});

const _maxQuery = 40;

/// The mention being typed before [cursor]: an @ at the start or after a space, and what follows
/// it. Null when there is none (an email, a lone "@ ", a new line, no cursor).
MentionAt? mentionAt(String text, int cursor) {
  if (cursor < 1 || cursor > text.length) return null;
  final at = text.lastIndexOf('@', cursor - 1);
  if (at < 0 || cursor - at - 1 > _maxQuery) return null;
  if (at > 0 && !_isSpace(text[at - 1])) return null;
  final query = text.substring(at + 1, cursor);
  if (query.contains('\n') || query.startsWith(' ')) return null;
  return (start: at, query: query);
}

bool _isSpace(String c) => c == ' ' || c == '\n' || c == '\t';

/// Who matches [query] (the start of the name or of any word in it, any case): Saarthi first,
/// then names that start with it, then names with a later word that does; at most [max].
List<MentionCandidate> suggestMentions(
  String query,
  List<ChatPerson> members, {
  bool saarthi = true,
  int max = 6,
}) {
  final q = query.toLowerCase();
  int? rank(String name) {
    final n = name.toLowerCase();
    if (n.startsWith(q)) return 0;
    if (q.contains(' ')) return null;
    return n.split(RegExp(r'\s+')).skip(1).any((w) => w.startsWith(q))
        ? 1
        : null;
  }

  final seen = <String>{};
  final ranked =
      <(int, MentionCandidate)>[
        for (final p in members)
          if (seen.add(p.id))
            if (rank(p.name) case final r?) (r, MentionCandidate.member(p)),
      ]..sort((a, b) {
        final byRank = a.$1.compareTo(b.$1);
        return byRank != 0
            ? byRank
            : a.$2.name.toLowerCase().compareTo(b.$2.name.toLowerCase());
      });
  return [
    if (saarthi && rank(MentionCandidate.assistant.name) != null)
      MentionCandidate.assistant,
    for (final (_, c) in ranked) c,
  ].take(max).toList();
}

/// [text] with the mention at [at] (typed up to [cursor]) replaced by `@name ` and where the
/// cursor goes after it. A space already after the cursor is not doubled.
({String text, int cursor}) insertMention(
  String text,
  MentionAt at,
  int cursor,
  MentionCandidate who,
) {
  final spaced = cursor < text.length && text[cursor] == ' ';
  final insert = '@$mentionMark${who.token}${spaced ? '' : ' '}';
  final out = text.replaceRange(at.start, cursor, insert);
  return (text: out, cursor: at.start + insert.length + (spaced ? 1 : 0));
}

/// A piece of a message: a mention, or plain text.
typedef MentionPart = ({String text, bool mention});

/// [body] split into chosen mentions (`@` + [mentionMark] + `saarthi` or one of [names], whole
/// words, longest name first) and the plain text around them.
List<MentionPart> mentionParts(String body, Iterable<String> names) {
  final byLength = {'saarthi', ...names}.toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  final parts = <MentionPart>[];
  var plainFrom = 0;
  var i = 0;
  while (i < body.length) {
    final at = body.indexOf('@', i);
    if (at < 0) break;
    i = at + 1;
    if (at > 0 && !_isSpace(body[at - 1]) && body[at - 1] != '(') continue;
    if (!body.startsWith(mentionMark, at + 1)) continue;
    final rest = body.substring(at + 2).toLowerCase();
    for (final name in byLength) {
      final n = name.toLowerCase();
      if (!rest.startsWith(n)) continue;
      final end = at + 2 + n.length;
      if (end < body.length && RegExp(r'[\w]').hasMatch(body[end])) continue;
      if (at > plainFrom)
        parts.add((text: body.substring(plainFrom, at), mention: false));
      parts.add((text: body.substring(at, end), mention: true));
      plainFrom = i = end;
      break;
    }
  }
  if (plainFrom < body.length)
    parts.add((text: body.substring(plainFrom), mention: false));
  return parts;
}

/// The message field: chosen mentions show in the accent colour, bold, as they will in the sent
/// message; the keyboard's composing underline still shows.
class MentionTextController extends TextEditingController {
  MentionTextController({super.text});

  /// Everyone else in the conversation (Saarthi is always known).
  List<String> names = const [];

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final text = value.text;
    final parts = mentionParts(text, names);
    if (!parts.any((p) => p.mention)) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final scheme = Theme.of(context).colorScheme;
    final mention = TextStyle(
      color: scheme.primary,
      fontWeight: FontWeight.w700,
    );
    final composing = withComposing && value.isComposingRangeValid
        ? value.composing
        : TextRange.empty;
    const underline = TextStyle(decoration: TextDecoration.underline);
    final spans = <TextSpan>[];
    var from = 0;
    for (final p in parts) {
      final to = from + p.text.length;
      // Split the part where the composing range starts and ends.
      final cuts = {
        from,
        to,
        if (composing.isValid) ...[composing.start, composing.end],
      }.where((c) => c >= from && c <= to).toList()..sort();
      for (var i = 0; i + 1 < cuts.length; i++) {
        final (a, b) = (cuts[i], cuts[i + 1]);
        if (a == b) continue;
        final inComposing =
            composing.isValid && a >= composing.start && b <= composing.end;
        var st = p.mention ? mention : null;
        if (inComposing) st = (st ?? const TextStyle()).merge(underline);
        spans.add(TextSpan(text: text.substring(a, b), style: st));
      }
      from = to;
    }
    return TextSpan(style: style, children: spans);
  }
}
