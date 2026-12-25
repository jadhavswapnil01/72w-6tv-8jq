// lib/features/ai/reader/pieces.dart
//
// Cuts a message into the word pieces our own Reader knows, exactly as it was taught (training/phone.py does the same, and is measured
// against the original on every hand-labelled message). A piece is a number for the model.
import 'dart:convert';

import 'package:flutter/foundation.dart';

class Pieces {
  Pieces(List<String> pieces, List<int> joins)
    : _ids = {for (var i = 0; i < pieces.length; i++) pieces[i]: i},
      _joins = {for (var i = 0; i + 2 < joins.length; i += 3) _pair(joins[i], joins[i + 1]): (i ~/ 3, joins[i + 2])} {
    begin = _ids['<bos>']!;
    end = _ids['<eos>']!;
    final unknown = _ids['<unk>']!;
    _bytes = [for (var b = 0; b < 256; b++) _ids['<0x${b.toRadixString(16).toUpperCase().padLeft(2, '0')}>'] ?? unknown];
  }

  /// From words.json. Slow (a hundred thousand joins): off the screen's thread.
  factory Pieces.read(String json) {
    final j = jsonDecode(json) as Map<String, dynamic>;
    return Pieces((j['pieces'] as List).cast<String>(), (j['joins'] as List).cast<int>());
  }

  static const _space = '▁';

  final Map<String, int> _ids;

  /// Two pieces that stand together: how early they are joined, and what they become.
  final Map<int, (int, int)> _joins;
  late final List<int> _bytes;
  late final int begin, end;

  static int _pair(int a, int b) => a << 20 | b;

  List<int> of(String text) {
    var t = text.replaceAll(' ', _space);
    if (!t.startsWith(_space)) t = '$_space$t';
    final out = <int>[], word = <int>[];
    void close() {
      _join(word);
      for (final p in word) {
        if (p >= 0) {
          out.add(p);
        } else {
          out.addAll(utf8.encode(String.fromCharCode(-p)).map((b) => _bytes[b]));
        }
      }
      word.clear();
    }

    for (final r in t.runes) {
      final c = String.fromCharCode(r);
      if (c == _space && word.isNotEmpty) close();
      word.add(_ids[c] ?? -r); // a letter it does not know stays itself, and is written as its bytes
    }
    close();
    return out;
  }

  /// The pair that is joined first, the leftmost of equals, until none is left.
  void _join(List<int> word) {
    while (true) {
      var at = -1, first = 1 << 40, becomes = 0;
      for (var i = 0; i + 1 < word.length; i++) {
        if (word[i] < 0 || word[i + 1] < 0) continue;
        final j = _joins[_pair(word[i], word[i + 1])];
        if (j != null && j.$1 < first) (at, first, becomes) = (i, j.$1, j.$2);
      }
      if (at < 0) return;
      word[at] = becomes;
      word.removeAt(at + 1);
    }
  }
}

/// A message as the model takes it: its pieces, and which of them are the message itself and not what was said before.
@immutable
class Cut {
  const Cut(this.ids, this.mine);

  final Int64List ids, mine;
}

/// [before]: what was said before. When there are too many pieces, first the end of that goes, then the end of the message.
Cut cut(Pieces p, String message, {String? before, int most = 160}) {
  final said = p.of(message).take(most - 2).toList(), room = most - said.length - 3;
  final earlier = before == null || room < 0 ? null : p.of(before).take(room);
  final ids = [
    p.begin,
    ...said,
    p.end,
    if (earlier != null) ...[...earlier, p.end],
  ];
  return Cut(Int64List.fromList(ids), Int64List.fromList([for (var i = 0; i < ids.length; i++) i > 0 && i <= said.length ? 1 : 0]));
}
