import 'dart:math' as math;

/// A piece of an answer that starts with this takes the place of everything written so far. The server shows an answer
/// while it is being written; when its last check changes something, it sends the whole text again (`replace`). It travels
/// inside the stream of words, so it can never overtake them.
const takeBack = '\u0000';

/// The answer so far with its next [piece].
String withPiece(String text, String piece) =>
    piece.startsWith(takeBack) ? piece.substring(takeBack.length) : text + piece;

/// How much of what they read stays when [now] takes the place of [was]: the words both begin with.
int sameStart(String was, String now) {
  var i = 0;
  while (i < was.length && i < now.length && was.codeUnitAt(i) == now.codeUnitAt(i)) {
    i++;
  }
  return i == was.length || i == now.length ? i : now.substring(0, i).lastIndexOf(RegExp(r'\s')) + 1;
}

/// Drops `<think>...</think>` blocks from a token stream (Qwen3 and DeepSeek R1
/// GGUF builds write their reasoning inline), even when a tag is split across
/// tokens, and trims the blank lines that follow one. A closing tag that was never opened becomes a new paragraph.
Stream<String> withoutThinking(Stream<String> tokens) async* {
  const open = '<think>', close = '</think>';
  var pending = '';
  var thinking = false;
  var atStart = true;

  String? take(String text) {
    final out = atStart ? text.trimLeft() : text;
    if (out.isEmpty) return null;
    atStart = false;
    return out;
  }

  await for (final token in tokens) {
    pending += token;
    while (true) {
      if (thinking) {
        final end = pending.indexOf(close);
        if (end < 0) {
          // Keep enough to spot a closing tag split across tokens.
          if (pending.length > close.length)
            pending = pending.substring(pending.length - close.length);
          break;
        }
        pending = pending.substring(end + close.length);
        thinking = false;
        atStart = true;
        continue;
      }
      final start = pending.indexOf(open), stray = pending.indexOf(close);
      if (stray >= 0 && (start < 0 || stray < start)) {
        if (take(pending.substring(0, stray).trimRight()) case final out?) yield out;
        final rest = pending.substring(stray + close.length).trimLeft();
        pending = atStart || rest.isEmpty ? rest : '\n\n$rest';
        continue;
      }
      if (start >= 0) {
        if (take(pending.substring(0, start)) case final out?) yield out;
        pending = pending.substring(start + open.length);
        thinking = true;
        continue;
      }
      final keep = math.max(_partialTagAtEnd(pending, open), _partialTagAtEnd(pending, close));
      if (take(pending.substring(0, pending.length - keep)) case final out?)
        yield out;
      pending = pending.substring(pending.length - keep);
      break;
    }
  }
  if (!thinking) {
    if (take(pending) case final out?) yield out;
  }
}

/// How many trailing characters of [text] could begin [tag].
int _partialTagAtEnd(String text, String tag) {
  for (var k = tag.length - 1; k > 0; k--) {
    if (text.endsWith(tag.substring(0, k))) return k;
  }
  return 0;
}

final _speakerLabel = RegExp(
  r'^\s*\**\s*(saarthi|assistant|answer)\s*\**\s*:\s*\**\s*',
  caseSensitive: false,
);

/// Drops a leading "Saarthi:" (or "Assistant:") the model wrote before its answer, even when it arrives
/// split across tokens. Text is held back only while it could still turn out to be such a label.
Stream<String> withoutSpeakerLabel(Stream<String> tokens) async* {
  var head = '';
  var decided = false;
  await for (final token in tokens) {
    if (token.startsWith(takeBack)) {
      // The answer from its beginning again, or nothing yet and a new beginning to come.
      final again = token.substring(takeBack.length).replaceFirst(_speakerLabel, '');
      head = '';
      decided = again.isNotEmpty;
      yield '$takeBack$again';
      continue;
    }
    if (decided) {
      yield token;
      continue;
    }
    head += token;
    final label = _speakerLabel.firstMatch(head);
    if (label != null) {
      decided = true;
      final rest = head.substring(label.end);
      if (rest.isNotEmpty) yield rest;
    } else if (head.length >= 18 || !_couldBeLabel(head)) {
      decided = true;
      yield head;
    }
  }
  if (!decided && head.isNotEmpty) yield head.replaceFirst(_speakerLabel, '');
}

bool _couldBeLabel(String head) {
  final t = head.trimLeft().replaceAll('*', '').toLowerCase();
  if (t.isEmpty) return true;
  for (final name in const ['saarthi', 'assistant', 'answer']) {
    if (name.startsWith(t) ||
        (t.startsWith(name) && t.substring(name.length).trim().isEmpty))
      return true;
  }
  return false;
}
