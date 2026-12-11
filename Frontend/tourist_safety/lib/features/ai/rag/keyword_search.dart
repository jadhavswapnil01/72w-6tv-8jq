import 'dart:math' as math;

import 'kb_chunker.dart';

/// Ranks [chunks] by the words they share with [query] (BM25), best first, at
/// most [topK]. Used where no embedder runs (below Android 11) or before one is
/// downloaded; a city guide is a few hundred passages, so a scan is instant.
List<KbChunk> keywordSearch(
  List<KbChunk> chunks,
  String query, {
  int topK = 4,
}) {
  final terms = _terms(query).toSet();
  if (terms.isEmpty || chunks.isEmpty) return const [];

  final docs = [for (final c in chunks) _terms(c.text)];
  final avgLen = docs.fold<int>(0, (sum, d) => sum + d.length) / docs.length;
  final df = <String, int>{
    for (final t in terms) t: docs.where((d) => d.contains(t)).length,
  };

  const k1 = 1.2, b = 0.75;
  final scored = <(int, double)>[];
  for (var i = 0; i < docs.length; i++) {
    final doc = docs[i];
    var score = 0.0;
    for (final t in terms) {
      final n = df[t]!;
      if (n == 0) continue;
      final tf = doc.where((w) => w == t).length;
      if (tf == 0) continue;
      final idf = math.log((docs.length - n + 0.5) / (n + 0.5) + 1);
      score +=
          idf * (tf * (k1 + 1)) / (tf + k1 * (1 - b + b * doc.length / avgLen));
    }
    if (score > 0) scored.add((i, score));
  }
  scored.sort(
    (a, b) =>
        b.$2.compareTo(a.$2) != 0 ? b.$2.compareTo(a.$2) : a.$1.compareTo(b.$1),
  );
  return [for (final (i, _) in scored.take(topK)) chunks[i]];
}

const _stop = {
  'a',
  'an',
  'and',
  'are',
  'as',
  'at',
  'be',
  'by',
  'can',
  'do',
  'does',
  'for',
  'from',
  'has',
  'have',
  'how',
  'i',
  'in',
  'is',
  'it',
  'its',
  'me',
  'my',
  'of',
  'on',
  'or',
  'should',
  'the',
  'there',
  'this',
  'to',
  'was',
  'what',
  'when',
  'where',
  'which',
  'who',
  'why',
  'will',
  'with',
  'you',
  'your',
};

List<String> _terms(String text) => [
  for (final raw in text.toLowerCase().split(RegExp('[^a-z0-9]+')))
    if (raw.length > 1 && !_stop.contains(raw)) _stem(raw),
];

String _stem(String w) => w.length > 3 && w.endsWith('s') && !w.endsWith('ss')
    ? w.substring(0, w.length - 1)
    : w;
