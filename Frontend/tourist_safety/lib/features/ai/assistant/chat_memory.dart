// lib/features/ai/assistant/chat_memory.dart
//
// A chat grows longer than a model on a phone can read, and half of it may have been answered by the server and half by the phone. What was
// said in it is found again by meaning: every question is filed together with its answer, by the model that searches the guides, and compared
// with what they ask now. Nothing is summed up and nothing leaves the phone.
//
// Measured on 26 December 2026 with a chat of 40 exchanges, 42 questions that look back and 30 that do not (design, section 31.2): one
// filing for question and answer together found the right exchange first for 35, with a small share for words both have in common for 39,
// and always among the first three. Filing every sentence costs three times as much and finds no more. Words alone miss five altogether.
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../engine/model_lifecycle.dart';
import '../rag/guide_vectors.dart' show QuestionNumbers;
import 'assistant_models.dart';
import 'assistant_router.dart';
import 'assistant_store.dart';
import 'chat_v2.dart' show isNoAnswer;
import 'follow_up.dart';

/// A question and its answer.
@immutable
class Exchange {
  Exchange({required this.id, required this.asked, required this.answered, required this.at, this.whole = '', this.online = false});

  /// Of the answer.
  final String id;
  final String asked;

  /// Its statements, each by itself.
  final List<String> answered;

  /// The answer as it stands in the chat.
  final String whole;
  final DateTime at;

  /// The server wrote the answer.
  final bool online;

  /// What is filed. More of a long answer blurs what it is about, and of a page they pasted its beginning and its end say it: all of one took
  /// a slow phone 18 seconds.
  late final String text = () {
    final all = answered.join(' '), long = asked.length;
    return '${long > 600 ? '${asked.substring(0, 400)} ${asked.substring(long - 200)}' : asked} ${all.length > 700 ? all.substring(0, 700) : all}';
  }();
  late final Set<String> words = _words(text);

  /// The [most] statements that share most with [question], in the order they were said.
  List<String> about(String question, {int most = 3}) {
    if (answered.length <= most) return answered;
    final words = _words(question);
    int shared(String s) => _words(s).intersection(words).length;
    // "Three that fit your budget:" says nothing without what follows.
    final some = [for (var i = 0; i < answered.length; i++) (i, answered[i].endsWith(':') ? -1 : shared(answered[i]))]
      ..sort((a, b) => a.$2 == b.$2 ? a.$1.compareTo(b.$1) : b.$2.compareTo(a.$2));
    return [for (final i in some.take(most).map((x) => x.$1).toList()..sort()) answered[i]];
  }
}

final _caption = RegExp(r'^\s*_[^_\n]+_\s*$', multiLine: true);
final _bullet = RegExp(r'^\s*(?:[-*•+]|\d+[.)]|#+|>)\s+');
final _marks = RegExp(r'\*\*|__|`');
final _link = RegExp(r'\[([^\]]+)\]\([^)]+\)');
final _ends = RegExp(r'(?<=[.!?।])\s+(?=[\p{Lu}\p{Lo}])', unicode: true);

/// The statements of an answer, without its marks and captions; short ones that follow each other are one.
List<String> statementsOf(String answer) {
  final out = <String>[];
  for (final line in answer.replaceAll(_caption, '').split('\n')) {
    final plain = line.replaceFirst(_bullet, '').replaceAllMapped(_link, (m) => m[1]!).replaceAll(_marks, '').trim();
    var first = true;
    for (final s in plain.split(_ends)) {
      if (s.trim().isEmpty) continue;
      if (!first && out.last.length + s.length < 90) {
        out.last = '${out.last} ${s.trim()}';
      } else {
        out.add(s.trim());
      }
      first = false;
    }
  }
  return out;
}

/// The exchange of an answer, as long as nothing in it changes: a long chat is not taken apart again for every question.
final _known = Expando<(int, Exchange)>();

/// What was asked and answered in [messages], oldest first. Greetings, failed answers and "I found nothing" are nothing to come back to.
/// What was quoted again stands where it was quoted: "how much was it per night?" after that means the hotels, not the taxi asked for last.
List<Exchange> exchangesOf(List<AssistantMessage> messages, {int? upTo}) {
  final out = <Exchange>[];
  final end = math.min(upTo ?? messages.length, messages.length);
  for (var i = 1; i < end; i++) {
    final q = messages[i - 1], a = messages[i];
    if (!q.fromUser || a.fromUser || a.streaming || a.failed || a.source == AnswerSource.none || isNoAnswer(a.depth)) continue;
    if (a.cards.where((c) => c['type'] == 'earlier').firstOrNull case final quoted?) {
      final again = out.indexWhere((e) => e.id == quoted['message']);
      if (again >= 0) out.add(out.removeAt(again));
      continue;
    }
    if (a.text.trim().isEmpty || a.text == stoppedText || looksBack(q.text)) continue;
    // "Too costly, leave it" may be answered with another idea; a greeting is not.
    if (isSmallTalk(q.text) && a.text.length < 100) continue;
    final size = Object.hash(q.text.length, a.text.length, a.cards.length);
    if (_known[a] case (final was, final e) when was == size) {
      out.add(e);
      continue;
    }
    out.add(
      Exchange(
        id: a.id,
        asked: q.text.trim(),
        // The names of the hotels it found may only stand on the card.
        answered: [
          ...statementsOf(a.text),
          for (final c in a.cards)
            if (c['fallback'] case final String f when f.trim().isNotEmpty && c['type'] != 'source_list') f.length > 300 ? '${f.substring(0, 299)}…' : f,
        ],
        whole: a.text,
        at: DateTime.fromMillisecondsSinceEpoch(q.createdAt),
        online: a.source == AnswerSource.online,
      ),
    );
    _known[a] = (size, out.last);
  }
  return out;
}

/// The same out of [turns] that were handed over as they are (a chat with friends).
List<Exchange> exchangesOfTurns(List<HistoryTurn> turns) => [
  for (var i = 1; i < turns.length; i++)
    if (turns[i - 1].user && !turns[i].user && !isSmallTalk(turns[i - 1].text))
      Exchange(id: 'turn$i', asked: turns[i - 1].text, answered: statementsOf(turns[i].text), whole: turns[i].text, at: DateTime.now()),
];

@immutable
class Recalled {
  const Recalled(this.exchange, this.score);

  final Exchange exchange;
  final double score;

}

/// Below the first, nothing was said about it; from the second on it surely was. Of 30 questions about something new none came over 0.765, of
/// ten that ask for what was never talked about one over 0.75.
const recallsFrom = 0.70, recallsSurely = 0.80;

const _share = 0.1;

final _word = RegExp(r'[\p{L}\p{M}\p{N}]+', unicode: true);
const _stop = {
  'the', 'an', 'of', 'to', 'in', 'is', 'was', 'were', 'are', 'did', 'do', 'does', 'you', 'me', 'we', 'my', 'our', 'for', 'and', 'on', 'at', 'it', 'that', 'which', 'what', //
  'who', 'how', 'much', 'many', 'when', 'where', 'why', 'kya', 'ka', 'ki', 'ke', 'tha', 'thi', 'hai', 'ko', 'se', 'mein', 'kitna', 'kitne', 'kitni', 'kab', 'say', 'said',
  'tell', 'told', 'mentioned', 'talked', 'gave', 'about', 'with', 'again', 'one', 'should', 'can', 'there', 'will', 'be', 'this', 'from', 'am', 'us', 'have', 'has', 'get',
  'go', 'want', 'any', 'good', 'suggest', 'suggested', 'earlier', 'before', 'bataya', 'batayi', 'bola', 'kaha', 'aapne', 'tumne', 'maine', 'mera', 'mere', 'meri', 'wala',
  'wale', 'wali', 'aur', 'hi', 'क्या', 'का', 'की', 'के', 'है', 'था', 'थी', 'को', 'से', 'में', 'आपने', 'मैंने', 'बताया', 'मेरा', 'मेरी', 'और', 'होता', 'आहे', 'होते',
};

/// Beginnings of words: "tickets" and "ticket", "Jaipur" and "jaipurwale".
Set<String> _words(String text) => {
  for (final m in _word.allMatches(text.toLowerCase()))
    if (m[0]!.length > 1 && !_stop.contains(m[0])) m[0]!.substring(0, math.min(5, m[0]!.length)),
};

/// The exchanges of [all] (oldest first) that have to do with [question], best first. [numbers]: the question by its meaning; [marks]: the
/// exchanges by theirs, as far as they have been filed. Without them the words alone have to do.
List<Recalled> recall(String question, List<Exchange> all, {Float32List? numbers, Map<String, Int8List> marks = const {}, int most = 3}) {
  if (all.isEmpty) return const [];
  final asked = _words(question), docs = [for (final e in all) e.words];
  final weigh = {for (final w in asked) w: math.log(1 + all.length / (docs.where((d) => d.contains(w)).length + 0.5))};
  final whole = weigh.values.fold(0.0, (a, b) => a + b);
  final hits = <Recalled>[];
  for (final (i, e) in all.indexed) {
    final share = whole == 0 ? 0.0 : asked.where(docs[i].contains).fold(0.0, (a, w) => a + weigh[w]!) / whole;
    final m = marks[e.id];
    final score = numbers != null && m != null ? _close(numbers, m) + _share * share : (share < 0.45 ? 0.0 : 0.64 + 0.2 * share);
    // What was changed later counts: of two that fit alike the later one.
    if (score > 0) hits.add(Recalled(e, score + 0.01 * i / all.length));
  }
  hits.sort((a, b) => b.score.compareTo(a.score));
  return hits.where((h) => h.score >= recallsFrom).take(most).toList();
}

/// Those of [all] that can be meant by "which museum in Delhi did you recommend": none where nobody ever spoke of Delhi, however well a
/// museum elsewhere fits.
List<Exchange> _ofThatPlace(String question, List<Exchange> all) {
  final places = {for (final w in placesIn(question)) ..._words(w)};
  return places.isEmpty || all.any((e) => e.words.any(places.contains)) ? all : const [];
}

double _close(Float32List q, Int8List m) {
  var sum = 0.0, long = 0;
  for (var i = 0; i < m.length; i++) {
    sum += q[i] * m[i];
    long += m[i] * m[i];
  }
  return long == 0 ? 0 : sum / math.sqrt(long);
}

/// [v] of length 1 as whole numbers, one byte each.
Int8List smallMarks(Float32List v) {
  final top = v.fold(0.0, (double a, b) => math.max(a, b.abs()));
  return Int8List.fromList([for (final x in v) top == 0 ? 0 : (x / top * 127).round()]);
}

class ChatMemory {
  ChatMemory({AssistantStore? store, Future<Float32List?> Function(String text)? file, Future<Float32List?> Function(String question)? ask})
    : _store = store ?? AssistantStore.instance,
      _file = file ?? ((t) => QuestionNumbers.instance.ofText(t, _dims)),
      _ask = ask ?? ((q) => QuestionNumbers.instance.of(q, _dims));

  static final instance = ChatMemory();
  static const _dims = 256;

  final AssistantStore _store;
  final Future<Float32List?> Function(String text) _file, _ask;

  /// Of the chat that was looked at last: answer id -> (letters of the exchange, its marks).
  var _marks = <String, (int, Int8List)>{};
  String? _chat;
  Future<void>? _filing;

  Future<void> _read(String chat) async {
    if (_chat == chat) return;
    final kept = await _store.marks(chat);
    _marks = {for (final MapEntry(:key, value: (letters, bytes)) in kept.entries) key: (letters, Int8List.sublistView(bytes))};
    _chat = chat;
  }

  /// An answer that was written again has to be filed again.
  bool _filed(Exchange e) => _marks[e.id]?.$1 == e.text.length;

  /// Files what is not filed yet, the newest first, one after the other and never beside an answer that is being written. [go]: whether it is
  /// still worth it. A slow phone takes half a second to a second for each.
  Future<void> file(String chat, List<Exchange> Function() all, {required bool Function() go}) =>
      _filing ??= _fileAll(chat, all, go).whenComplete(() => _filing = null);

  Future<void> _fileAll(String chat, List<Exchange> Function() all, bool Function() go) async {
    try {
      await _read(chat);
      final watch = Stopwatch()..start();
      var n = 0;
      while (go() && _chat == chat) {
        if (ModelLifecycle.instance.busy) {
          await Future<void>.delayed(const Duration(milliseconds: 700));
          continue;
        }
        final next = all().reversed.where((e) => !_filed(e)).firstOrNull;
        if (next == null) break;
        final numbers = await _file(next.text);
        if (numbers == null) break;
        final small = smallMarks(numbers), letters = next.text.length;
        if (_chat != chat) break;
        _marks[next.id] = (letters, small);
        await _store.mark(next.id, letters, Uint8List.sublistView(small));
        n++;
      }
      if (n > 0) debugPrint('[chat] $n exchange(s) filed in ${watch.elapsedMilliseconds} ms');
    } catch (e) {
      debugPrint('[chat] not filed: $e');
    }
  }

  /// What was said about [question] in this chat; when they ask for it and it was not here, in their other chats.
  Future<List<Recalled>> find(String question, String? chat, List<Exchange> exchanges, {int most = 3}) async {
    try {
      final all = _ofThatPlace(question, exchanges);
      if (chat != null) await _read(chat);
      final numbers = all.isEmpty && !looksBack(question) ? null : await _ask(question), watch = Stopwatch()..start();
      final here = recall(question, all, numbers: numbers, marks: {for (final e in all) if (_filed(e)) e.id: _marks[e.id]!.$2}, most: most);
      if (here.isNotEmpty || !looksBack(question)) {
        debugPrint('[chat] ${all.length} exchanges searched in ${watch.elapsedMilliseconds} ms, ${here.length} fit');
        return here;
      }
      final others = <String, List<AssistantMessage>>{};
      for (final m in await _store.elsewhere(chat ?? '')) {
        (others[m.conversationId] ??= []).add(m);
      }
      final before = _ofThatPlace(question, [for (final c in others.values) ...exchangesOf(c)]), marks = <String, Int8List>{};
      for (final c in others.keys) {
        for (final MapEntry(:key, value: (_, bytes)) in (await _store.marks(c)).entries) {
          marks[key] = Int8List.sublistView(bytes);
        }
      }
      final found = recall(question, before, numbers: numbers, marks: marks, most: most);
      debugPrint('[chat] not here; ${before.length} exchanges of ${others.length} other chats, ${found.length} fit');
      return found;
    } catch (e) {
      debugPrint('[chat] not searched: $e');
      return const [];
    }
  }

  /// At sign-out and when chats are deleted.
  void forget() {
    _marks = {};
    _chat = null;
  }
}

/// It only says again what was answered further up, or in another chat.
bool saysAgain(AssistantMessage message) => message.cards.any((c) => c['type'] == 'earlier');
